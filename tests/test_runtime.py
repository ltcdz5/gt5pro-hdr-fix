import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
import json
import base64

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'module'

class RuntimeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.module = self.root / 'module'
        shutil.copytree(MODULE, self.module)
        for directory in ['proc', 'sys/module/sidecar56/parameters', 'data/adb', 'data/system', 'data/local/tmp', 'my_product/vendor/etc']:
            (self.root / directory).mkdir(parents=True)
        self.state = self.root / 'data/adb/hdrfix'
        self.proc = self.root / 'proc/sdehdrlut_land'
        self.port = self.root / 'proc/sdehdrlut_port'
        self.enable = self.root / 'sys/module/sidecar56/parameters/enable'
        self.conf = self.root / 'data/adb/hdrfix.conf'
        self.xml = self.root / 'data/system/display_brightness_app_list.xml'
        self.stock = self.root / 'my_product/vendor/etc/display_brightness_app_list.xml'
        for p in self.module.glob('*.sh'):
            text = p.read_text()
            text = text.replace('/system/bin/sh', '/bin/sh')
            for prefix in ['/data/', '/proc/', '/sys/', '/my_product/']:
                text = text.replace(prefix, f'{self.root}{prefix}')
            p.write_text(text)
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        for name, cmd in {
            'lsmod': f'test ! -f "{self.root}/loaded" || echo sidecar56',
            'insmod': f'touch "{self.root}/loaded" "{self.proc}" "{self.port}"; echo 0 > "{self.enable}"',
            'rmmod': f'rm -f "{self.root}/loaded"',
            'sleep': 'exit 0', 'nohup': 'exit 0', 'getprop': 'echo 1', 'chcon': 'exit 0', 'chown': 'exit 0',
                        'uname': 'echo 6.1.157-android14-11-o-gdb34703cc893',
        }.items():
            path = self.bin / name
            path.write_text(f'#!/bin/sh\n{cmd}\n')
            path.chmod(0o755)

    def run_script(self, name, *args):
        return subprocess.run(['sh', self.module / name, *args], text=True, capture_output=True, timeout=10,
                              env={**os.environ, 'PATH': f'{self.bin}:{os.environ["PATH"]}'})

    def test_unavailable_kernel_write_is_an_error(self):
        enable = self.root / 'sys/module/sidecar56/parameters/enable'
        enable.mkdir()
        result = self.run_script('webctl.sh', 'reset', 'stock')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.conf.exists())

    def test_stock_survives_boot_and_is_original_in_both_orientations(self):
        (self.root / 'sys/module/sidecar56/parameters/enable').write_text('1\n')
        result = self.run_script('webctl.sh', 'reset', 'stock')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / 'sys/module/sidecar56/parameters/enable').read_text().strip(), '0')
        (self.root / 'loaded').touch()
        self.assertEqual(self.run_script('service.sh').returncode, 0)
        self.assertEqual((self.root / 'sys/module/sidecar56/parameters/enable').read_text().strip(), '0')

    def test_manual_off_persists_and_late_service_respects_it(self):
        self.assertEqual(self.run_script('hdr_lut.sh', 'off').returncode, 0)
        self.assertTrue((self.state / 'skip_sidecar').exists())
        self.assertEqual(self.run_script('service.sh').returncode, 0)
        self.assertFalse((self.root / 'loaded').exists())

    def test_dynamic_xml_preserves_existing_override_across_uninstall(self):
        original = '<root>\n<hdr_enhance_method>\n<app>org.videolan.vlc</app>\n<factor>2.0</factor>\n</hdr_enhance_method>\n<other>preserve</other>\n</root>\n'
        self.stock.write_text(original)
        override = original.replace('preserve', 'user override')
        self.xml.write_text(override)
        for _ in range(2):
            self.assertEqual(self.run_script('post-fs-data.sh').returncode, 0)
            self.assertIn('<factor>19.0</factor>', self.xml.read_text())
            self.assertIn('<other>user override</other>', self.xml.read_text())
        self.assertEqual(self.run_script('uninstall.sh').returncode, 0)
        self.assertEqual(self.xml.read_text(), override)

    def test_default_boot_does_not_start_debug_logger(self):
        self.assertEqual(self.run_script('post-fs-data.sh').returncode, 0)
        self.assertFalse((self.state / 'debug.pid').exists())

    def test_webui_lock_uses_ksu_busybox_file_mode(self):
        busybox = self.root / 'data/adb/ksu/bin/busybox'
        busybox.parent.mkdir(parents=True)
        busybox.write_text(
            '#!/bin/sh\n'
            '[ "$1" = flock ] || exit 2\n'
            'shift\n'
            'lock=$1\n'
            'shift\n'
            'test "$lock" = "$HDRFIX_TEST_LOCK" || exit 3\n'
            'exec flock -w 2 "$lock" "$@"\n'
        )
        busybox.chmod(0o755)
        lock = self.root / 'data/adb/hdrfix/control.lock'
        os.environ['HDRFIX_TEST_LOCK'] = str(lock)
        self.addCleanup(os.environ.pop, 'HDRFIX_TEST_LOCK', None)
        result = self.run_script('webctl.sh', 'json')
        self.assertEqual(result.returncode, 0, result.stderr)
        json.loads(result.stdout)
        result = self.run_script('hdr_lut.sh', 'status')
        self.assertEqual(result.returncode, 0, result.stderr)
        result = self.run_script('webctl.sh', 'reset', 'cal')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.enable.read_text().strip(), '1')

    def test_debug_hdr_state_has_exactly_eight_hex_digits(self):
        debug = (self.module / 'debug.sh').read_text()
        parser = re.search(r"ST=\$\(service call SurfaceFlinger 21012 2>/dev/null (\| .*)\)$", debug, re.M).group(1)
        result = subprocess.run(['sh', '-c', f'cat {parser}'], input="Result: Parcel(\t00000001    '....')\n",
                                text=True, capture_output=True)
        self.assertEqual(result.stdout.strip(), '00000001')

    def test_apply_save_load_and_boot(self):
        payload = (MODULE / 'base_land.bin').read_bytes()
        b64 = base64.b64encode(payload).decode()
        result = self.run_script('webctl.sh', 'apply', b64, *(['1.00'] * 9))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.proc.read_bytes(), payload)
        self.assertEqual(self.port.read_bytes(), (MODULE / 'ghdr_port.bin').read_bytes())
        self.assertEqual(self.enable.read_text().strip(), '1')
        self.assertEqual(self.run_script('webctl.sh', 'saveuser').returncode, 0)
        self.assertEqual(self.run_script('webctl.sh', 'reset', 'stock').returncode, 0)
        self.assertEqual(self.run_script('webctl.sh', 'loaduser').returncode, 0)
        self.assertEqual(self.proc.read_bytes(), payload)
        self.assertEqual(json.loads(self.run_script('webctl.sh', 'json').stdout)['preset'], 'user')
        self.assertEqual(self.run_script('hdr_lut.sh', 'boot').returncode, 0)
        self.assertEqual(self.proc.read_bytes(), payload)

    def test_stock_save_and_restore_keeps_correction_disabled(self):
        self.enable.write_text('1\n')
        self.assertEqual(self.run_script('webctl.sh', 'reset', 'stock').returncode, 0)
        self.assertEqual(self.run_script('webctl.sh', 'saveuser').returncode, 0)
        self.assertEqual(self.run_script('webctl.sh', 'reset', 'cal').returncode, 0)
        self.assertEqual(self.enable.read_text().strip(), '1')
        self.assertEqual(self.run_script('webctl.sh', 'loaduser').returncode, 0)
        self.assertEqual(self.enable.read_text().strip(), '0')

    def test_legacy_custom_lut_takes_precedence_over_stale_stock_label(self):
        self.state.mkdir()
        payload = (MODULE / 'base_land.bin').read_bytes()
        (self.state / 'land_custom.bin').write_bytes(payload)
        self.conf.write_text('preset=stock\nenable=1\n')
        result = self.run_script('hdr_lut.sh', 'boot')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.proc.read_bytes(), payload)
        self.assertEqual(self.enable.read_text().strip(), '1')
        self.assertEqual(json.loads(self.run_script('webctl.sh', 'json').stdout)['preset'], 'custom')

    def test_invalid_apply_preserves_current_preset(self):
        before = 'preset=stock\nenable=0\n'
        self.conf.write_text(before)
        result = self.run_script('webctl.sh', 'apply', 'short', *(['1.00'] * 9))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.conf.read_text(), before)
        self.assertFalse(self.proc.exists())

    def test_kernel_preserves_driver_payload(self):
        source = (ROOT / 'src/sidecar56.c').read_text()
        start = source.index('static int enter(')
        end = source.index('static int open_tbl(')
        self.assertNotRegex(source[start:end], r'memcpy\(d,')
        self.assertIn('register_kretprobe(', source)

    def test_update_channel_remains_stable(self):
        props = dict(line.split('=',1) for line in (MODULE/'module.prop').read_text().splitlines())
        self.assertEqual(props['id'], 'hdrfix')
        self.assertGreater(int(props['versionCode']), 0)
        self.assertEqual(props['updateJson'], 'https://raw.githubusercontent.com/ltcdz5/gt5pro-hdr-fix/main/update.json')
        stable = json.loads((ROOT / 'update.json').read_text())
        self.assertNotIn('-', stable['version'])
        if '-' in props['version']:
            self.assertNotIn(props['version'], stable['zipUrl'])
            self.assertGreater(int(props['versionCode']), stable['versionCode'])

if __name__ == '__main__':
    unittest.main()
