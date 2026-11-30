// SPDX-License-Identifier: GPL-2.0-only
#include <linux/atomic.h>
#include <linux/kprobes.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/proc_fs.h>
#include <linux/slab.h>
#include <linux/spinlock.h>
#include <linux/uaccess.h>
#include <linux/vmalloc.h>
#include "lut_match.h"

#define MAX_ACTIVE 2

/* Verified prefix of the target ARM64 driver's sde_hw_cp_cfg. */
struct cp_cfg_head { const u8 *payload; u32 len; };

struct table {
	u8 *buf;
	struct proc_dir_entry *entry;
	atomic_long_t hits;
};

struct table_file {
	struct table *table;
	u8 *staging;
};

struct call_data {
	struct cp_cfg_head *cfg;
	const u8 *original;
	unsigned int slot;
};

static struct table land, port;
static u8 *replacement[MAX_ACTIVE];
static bool slot_busy[MAX_ACTIVE];
static struct proc_dir_entry *stat_entry;
static DEFINE_RAW_SPINLOCK(table_lock);
static DEFINE_RAW_SPINLOCK(fingerprint_lock);
static DEFINE_MUTEX(table_io_lock);
static atomic_long_t calls, others;
static atomic_long_t cache_hits, fallback_hits;
static struct lut_fingerprint_cache fingerprint_cache;
static u32 last_fp;
static int enable = 1;
module_param(enable, int, 0600);

static u32 fingerprint(const u8 *payload)
{
	u32 fp;

	if (!fingerprint_cache.bytes || !raw_spin_trylock(&fingerprint_lock))
		return fnv32(payload, GAMUT_SZ);
	if (lut_cached_fingerprint(&fingerprint_cache, payload, &fp)) {
		raw_spin_unlock(&fingerprint_lock);
		atomic_long_inc(&cache_hits);
		return fp;
	}
	raw_spin_unlock(&fingerprint_lock);

	fp = fnv32(payload, GAMUT_SZ);
	if (raw_spin_trylock(&fingerprint_lock)) {
		lut_cache_store(&fingerprint_cache, payload, fp);
		raw_spin_unlock(&fingerprint_lock);
	}
	return fp;
}

static int enter(struct kretprobe_instance *instance, struct pt_regs *regs)
{
	struct cp_cfg_head *cfg = (void *)regs->regs[1];
	struct call_data *call = (void *)instance->data;
	struct table *table;
	const u8 *payload;
	unsigned long flags;
	enum lut_kind kind;
	u32 fp;
	unsigned int slot;

	if (!READ_ONCE(enable) || !cfg || cfg->len != GAMUT_SZ)
		return 1;
	payload = cfg->payload;
	if (!payload || !lut_mode17(payload))
		return 1;
	if (!READ_ONCE(land.buf) && !READ_ONCE(port.buf))
		return 1;

	atomic_long_inc(&calls);
	fp = fingerprint(payload);
	WRITE_ONCE(last_fp, fp);
	kind = lut_kind(fp, payload, READ_ONCE(land.buf) != NULL);
	switch (kind) {
	case LUT_LAND: table = &land; break;
	case LUT_PORT_FALLBACK:
	case LUT_PORT: table = &port; break;
	default: goto skip;
	}

	/* Pin the return handler and its per-call buffer through the driver call. */
	if (!try_module_get(THIS_MODULE))
		goto skip;
	raw_spin_lock_irqsave(&table_lock, flags);
	for (slot = 0; slot < MAX_ACTIVE; slot++)
		if (!slot_busy[slot])
			break;
	if (!table->buf || slot == MAX_ACTIVE) {
		raw_spin_unlock_irqrestore(&table_lock, flags);
		module_put(THIS_MODULE);
		goto skip;
	}
	slot_busy[slot] = true;
	memcpy(replacement[slot], table->buf, GAMUT_SZ);
	raw_spin_unlock_irqrestore(&table_lock, flags);
	call->cfg = cfg;
	call->original = payload;
	call->slot = slot;
	cfg->payload = replacement[slot];
	atomic_long_inc(&table->hits);
	if (kind == LUT_PORT_FALLBACK)
		atomic_long_inc(&fallback_hits);
	return 0;

skip:
	atomic_long_inc(&others);
	return 1;
}

static int leave(struct kretprobe_instance *instance, struct pt_regs *regs)
{
	struct call_data *call = (void *)instance->data;

	unsigned long flags;

	call->cfg->payload = call->original;
	raw_spin_lock_irqsave(&table_lock, flags);
	slot_busy[call->slot] = false;
	raw_spin_unlock_irqrestore(&table_lock, flags);
	module_put(THIS_MODULE);
	return 0;
}

static struct kretprobe probe = {
	.kp.symbol_name = "reg_dmav2_setup_dspp_3d_gamutv43",
	.entry_handler = enter,
	.handler = leave,
	.data_size = sizeof(struct call_data),
	.maxactive = MAX_ACTIVE,
};

static int open_tbl(struct inode *inode, struct file *file)
{
	struct table_file *state;

	state = kzalloc(sizeof(*state), GFP_KERNEL);
	if (!state)
		return -ENOMEM;
	state->table = pde_data(inode);
	file->private_data = state;
	return nonseekable_open(inode, file);
}

static int close_tbl(struct inode *inode, struct file *file)
{
	struct table_file *state = file->private_data;

	kvfree(state->staging);
	kfree(state);
	return 0;
}

static ssize_t rd_tbl(struct file *file, char __user *buf, size_t len, loff_t *pos)
{
	struct table_file *state = file->private_data;
	ssize_t rc = 0;

	mutex_lock(&table_io_lock);
	if (state->table->buf)
		rc = simple_read_from_buffer(buf, len, pos, state->table->buf, GAMUT_SZ);
	mutex_unlock(&table_io_lock);
	return rc;
}

static ssize_t wr_tbl(struct file *file, const char __user *buf, size_t len, loff_t *pos)
{
	struct table_file *state = file->private_data;
	unsigned long flags;
	u8 *old;
	ssize_t rc;

	if (!len)
		return 0;
	mutex_lock(&table_io_lock);
	if (*pos < 0 || *pos >= GAMUT_SZ || len > GAMUT_SZ - *pos) {
		rc = -EINVAL;
		goto out;
	}
	if (!state->staging) {
		if (*pos) {
			rc = -EINVAL;
			goto out;
		}
		state->staging = kvmalloc(GAMUT_SZ, GFP_KERNEL);
		if (!state->staging) {
			rc = -ENOMEM;
			goto out;
		}
	}
	if (copy_from_user(state->staging + *pos, buf, len)) {
		rc = -EFAULT;
		goto out;
	}
	if (*pos + len == GAMUT_SZ) {
		if (!lut_valid(state->staging)) {
			rc = -EINVAL;
			goto out;
		}
		raw_spin_lock_irqsave(&table_lock, flags);
		old = state->table->buf;
		WRITE_ONCE(state->table->buf, state->staging);
		state->staging = NULL;
		raw_spin_unlock_irqrestore(&table_lock, flags);
		kvfree(old);
	}
	*pos += len;
	rc = len;
out:
	mutex_unlock(&table_io_lock);
	return rc;
}

static ssize_t rd_stat(struct file *file, char __user *buf, size_t len, loff_t *pos)
{
	char stats[256];
	int size = scnprintf(stats, sizeof(stats),
		"calls=%ld land=%ld port=%ld other=%ld fp=%#010x en=%d missed=%d cache=%ld fallback=%ld\n",
		atomic_long_read(&calls), atomic_long_read(&land.hits),
		atomic_long_read(&port.hits), atomic_long_read(&others),
		READ_ONCE(last_fp), READ_ONCE(enable), READ_ONCE(probe.nmissed),
		atomic_long_read(&cache_hits), atomic_long_read(&fallback_hits));

	return simple_read_from_buffer(buf, len, pos, stats, size);
}

static const struct proc_ops table_ops = {
	.proc_open = open_tbl, .proc_release = close_tbl,
	.proc_read = rd_tbl, .proc_write = wr_tbl, .proc_lseek = noop_llseek,
};
static const struct proc_ops stats_ops = { .proc_read = rd_stat };

static void free_all(void)
{
	unsigned int slot;

	proc_remove(land.entry);
	proc_remove(port.entry);
	proc_remove(stat_entry);
	kvfree(land.buf);
	kvfree(port.buf);
	kvfree(fingerprint_cache.bytes);
	for (slot = 0; slot < MAX_ACTIVE; slot++)
		kvfree(replacement[slot]);
}

static int __init s56_init(void)
{
	int rc = -ENOMEM;
	unsigned int slot;

	BUILD_BUG_ON(sizeof(struct call_data) > KRETPROBE_MAX_DATA_SIZE);
	for (slot = 0; slot < MAX_ACTIVE; slot++) {
		replacement[slot] = kvmalloc(GAMUT_SZ, GFP_KERNEL);
		if (!replacement[slot])
			goto fail;
	}
	fingerprint_cache.bytes = kvmalloc(GAMUT_SZ, GFP_KERNEL | __GFP_NOWARN);

	land.entry = proc_create_data("sdehdrlut_land", 0644, NULL, &table_ops, &land);
	port.entry = proc_create_data("sdehdrlut_port", 0644, NULL, &table_ops, &port);
	stat_entry = proc_create("sdehdrstat", 0444, NULL, &stats_ops);
	if (land.entry && port.entry && stat_entry)
		rc = register_kretprobe(&probe);
	if (!rc)
		return 0;
fail:
	free_all();
	return rc;
}

static void __exit s56_exit(void)
{
	unregister_kretprobe(&probe);
	free_all();
}
module_init(s56_init);
module_exit(s56_exit);
MODULE_LICENSE("GPL");
