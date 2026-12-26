#!/usr/bin/env python3
"""Offline, synthetic artwork cache tests; never performs any network request."""
import importlib.util
import io
import os
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from PIL import Image

spec = importlib.util.spec_from_file_location("art_cache", Path(__file__).with_name("art-cache.py"))
art = importlib.util.module_from_spec(spec)
spec.loader.exec_module(art)


class Artwork(unittest.TestCase):
    def test_unknown_host_rejected_without_network(self):
        rejected = [
            'http://i.ytimg.com/img.png', 'https://example.invalid/test.png',
            'https://ytimg.com.example.invalid/test.png', 'https://i.ytimg.com:8443/test.png',
            'https://user@i.ytimg.com/test.png', 'https://i.ytimg.com@example.invalid/test.png',
        ]
        with patch.object(art.urllib.request, 'build_opener', side_effect=AssertionError("Network opened")):
            for url in rejected:
                with self.subTest(url=url), self.assertRaises(ValueError):
                    art.fetch(url)
        self.assertTrue(art.remote_url('https://i.ytimg.com/test.png'))
        self.assertTrue(art.remote_url('https://i1.sndcdn.com/test.png'))

    def test_redirect_checks(self):
        handler = art.HttpsOnly()
        for target in ('http://i.ytimg.com/test.png', 'https://example.invalid/test.png'):
            with self.assertRaises(ValueError):
                handler.redirect_request(None, None, 302, "", {}, target)

    def test_private_normalized_output(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            original = base / 'тест пробел.gif'
            Image.new('RGB',(40,32),'#8877aa').save(original)
            cached, side = art.save(base/'cache', original.as_uri())
            self.assertEqual(side, 40)
            self.assertEqual(cached.stat().st_mode & 0o777, 0o600)
            self.assertEqual(cached.parent.stat().st_mode & 0o777, 0o700)
            with Image.open(cached) as image:
                self.assertEqual(image.format,'PNG')
                self.assertEqual(image.size,(40,32))
            with self.assertRaises(ValueError):
                art.save(base/'cache', 'data:image/png;base64,AAAA')

    def test_metadata_and_dimensions_match_returned_png(self):
        original = io.BytesIO()
        Image.new('RGB', (3000, 12)).save(original, format='PNG', icc_profile=b'synthetic-icc-fixture')
        normalized, side = art.normalized_image(original.getvalue())
        with Image.open(io.BytesIO(normalized)) as image:
            self.assertEqual(max(image.size), 2048)
            self.assertEqual(side, max(image.size))
            self.assertNotIn('icc_profile', image.info)
            self.assertFalse(image.info)
        with tempfile.TemporaryDirectory() as directory, patch.object(art, 'fetch', return_value=original.getvalue()) as fetch:
            url = 'https://i1.sndcdn.com/sample'
            thumb, side = art.save(Path(directory), url, thumbnail=True)
            full, full_side = art.save(Path(directory), url)
            self.assertNotEqual(thumb, full)
            self.assertEqual(side, 256)
            self.assertEqual(full_side, 2048)
            self.assertEqual(art.save(Path(directory), url, thumbnail=True), (thumb, side))
            self.assertEqual(fetch.call_count, 2)

    def test_cli_stdin_without_private_arguments(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            src = base / 'private test.png'
            Image.new('RGB',(32,32)).save(src)
            args = [sys.executable, str(Path(__file__).with_name('art-cache.py')), str(base / 'cache')]
            payload = json.dumps({'url':src.as_uri()}).encode() + b'\n'
            run = subprocess.run(args, input=payload, capture_output=True, timeout=5)
            self.assertEqual(run.returncode, 0)
            self.assertEqual(json.loads(run.stdout)['side'], 32)
            self.assertNotIn(src.name.encode(), run.stdout + run.stderr)
            for invalid in [b'x' * 32769, b'{}\n', b'{"url":1}\n', json.dumps({'url':src.as_uri(),'thumbnail':True}).encode()+b'\n']:
                run = subprocess.run(args,input=invalid,capture_output=True,timeout=5)
                self.assertNotEqual(run.returncode,0)
                self.assertEqual(run.stdout + run.stderr,b'')

    def test_bad_local_files(self):
        with tempfile.TemporaryDirectory() as directory:
            base=Path(directory)
            fake=base/'test.png';fake.write_bytes(b'non-image')
            with self.assertRaises(Exception):art.save(base/'cache',fake.as_uri())
            fifo=base/'fifo';os.mkfifo(fifo)
            with self.assertRaises(ValueError):art.read_local(fifo)
            link=base/'link';link.symlink_to(fake)
            with self.assertRaises(ValueError):art.read_local(link)
            wide=io.BytesIO();Image.new('RGB',(4097,1)).save(wide,format='PNG')
            with self.assertRaises(ValueError):art.normalized_image(wide.getvalue())


if __name__ == '__main__':
    unittest.main()
