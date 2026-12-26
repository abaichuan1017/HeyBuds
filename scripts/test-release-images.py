#!/usr/bin/env python3
"""Check release notes, independent ownership and exact public download destinations."""
from pathlib import Path
import unittest
from release_images import BUDS_IMAGES, CLASSIC, HELPER, MODERN, SPEAKER, release_owner, verify_notes


class SuiteNotes(unittest.TestCase):
    def setUp(self):
        guide = (Path(__file__).resolve().parents[1] / 'docs/RELEASING.md').read_text(encoding='utf-8')
        self.buds, self.speaker = [line for line in guide.splitlines() if line.startswith('<!-- heysound:')]
        self.links = [f'[{name}](https://github.com/HeySound/HeyBuds/releases/download/v2.0/{name})'
                      for name in BUDS_IMAGES]
        self.links.append(f'[Speaker](https://github.com/HeySound/HeySpeaker/releases/download/v0.3/{SPEAKER})')
        self.notes = '\n'.join(self.links + [self.buds])
        self.speaker_notes = '\n'.join(self.links[-1:] + [self.speaker])

    def test_original_feed_only_for_pre_transfer_builds(self):
        for build in (31, 1000, 1402):
            self.assertEqual(release_owner(build), 'abaichuan1017')
        for build in (32, 999, 2000, 2001):
            self.assertEqual(release_owner(build), 'HeySound')

    def test_each_release_has_its_own_profile(self):
        verify_notes(self.notes)
        verify_notes(self.notes.replace('\n', '\r\n'))
        verify_notes(self.speaker_notes, speaker=True)
        verify_notes(self.speaker_notes + '\n' + self.links[2], speaker=True)

    def test_missing_or_mismatched_profile_stops_setup(self):
        for text in (self.notes.replace(self.buds, ''), self.notes + '\n' + self.buds,
                     self.notes + '\n ' + self.speaker, self.notes.replace('buds-v1', 'speaker-v1'),
                     self.notes.replace('"build":2000', '"build":2,"build":2000'),
                     self.notes.replace('"asset":"' + MODERN, '"asset":"' + HELPER),
                     self.notes.replace('heysound:v1', 'heysound:v2')):
            with self.subTest(text=text), self.assertRaises(ValueError):
                verify_notes(text)

    def test_wrong_speaker_repository_or_version(self):
        for text in (self.speaker_notes.replace(self.speaker, self.buds),
                     self.speaker_notes.replace('HeySound/HeySpeaker', 'HeySound/HeyBuds'),
                     self.speaker_notes.replace('"build":4', '"build":2'),
                     self.speaker_notes.replace('v0.3', 'v0.2')):
            with self.subTest(text=text), self.assertRaises(ValueError):
                verify_notes(text, speaker=True)

    def test_misdirected_and_reordered_links(self):
        for text in (self.notes.replace(CLASSIC, MODERN), self.notes.replace(SPEAKER, HELPER),
                     self.notes.replace('download/v2.0', 'download/latest'),
                     self.notes.replace('HeySound/HeyBuds', 'abaichuan1017/HeyBuds'),
                     self.notes.replace('HeySpeaker/releases/download/v0.3', 'HeyBuds/releases/download/v2.0'),
                     '\n'.join(list(reversed(self.links)) + [self.buds])):
            with self.subTest(text=text), self.assertRaises(ValueError):
                verify_notes(text)


if __name__ == '__main__':
    unittest.main()
