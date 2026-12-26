#!/usr/bin/env python3
"""Verify the release contract without downloading files or using signing credentials."""
from pathlib import Path
import unittest
from release_images import CLASSIC, HELPER, IMAGES, MODERN, RELEASES, SPEAKER, verify_notes


class SuiteNotes(unittest.TestCase):
    def setUp(self):
        guide = (Path(__file__).resolve().parents[1] / 'docs/RELEASING.md').read_text(encoding='utf-8')
        self.markers = [line for line in guide.splitlines() if line.startswith('<!-- heysound:')]
        self.links = [f'[{name}]({RELEASES}/download/v2.0/{name})' for name in IMAGES]
        self.notes = '\n'.join(self.links + self.markers)

    def test_shared_downloads_and_both_profiles(self):
        verify_notes(self.notes)
        verify_notes(self.notes.replace('\n', '\r\n'))

    def test_missing_or_mismatched_profile_stops_setup(self):
        for text in (self.notes.replace(self.markers[1], ''), self.notes + '\n' + self.markers[0],
                     self.notes.replace('buds-v1', 'speaker-v1'), self.notes.replace('"build":2,', '"build":3,'),
                     self.notes.replace('"asset":"' + MODERN, '"asset":"' + HELPER),
                     self.notes.replace('heysound:v1', 'heysound:v2')):
            with self.subTest(text=text), self.assertRaises(ValueError):
                verify_notes(text)

    def test_misdirected_and_reordered_links(self):
        for text in (self.notes.replace(CLASSIC, MODERN), self.notes.replace(SPEAKER, HELPER),
                     self.notes.replace('download/v2.0', 'download/latest'),
                     '\n'.join(list(reversed(self.links)) + self.markers)):
            with self.subTest(text=text), self.assertRaises(ValueError):
                verify_notes(text)


if __name__ == '__main__':
    unittest.main()
