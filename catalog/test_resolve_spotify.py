import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from resolve_spotify import Spotify, resolve, select_match

URL = 'https://open.spotify.com/track/' + 'A' * 22
TRACK = {'id': 'test', 'title': 'Song', 'artist': 'Artist', 'isrcs': []}
ITEM = {'id': 'A' * 22, 'name': 'Song', 'artists': [{'name': 'Artist'}],
        'external_urls': {'spotify': URL}, 'external_ids': {'isrc': 'GB1234567890'}}


class ResolverTests(unittest.TestCase):
    def test_wrong_performer_or_version_never_selected(self):
        for changes in ({'artists': [{'name': 'Other'}]}, {'name': 'Song (Live)'},
                        {'external_urls': {'spotify': 'https://example.com/track'}},
                        {'is_playable': False}):
            item = dict(ITEM, **changes)
            self.assertIsNone(select_match(TRACK, [item])[0])

    def test_ambiguous_recordings_and_truncated_results_rejected(self):
        other = dict(ITEM, id='B' * 22, external_ids={'isrc': 'OTHER'})
        self.assertEqual(select_match(TRACK, [ITEM, other])[1], 'ambiguous_recordings')
        self.assertEqual(select_match(TRACK, [ITEM], incomplete=True)[1], 'too_many_results')
        self.assertEqual(select_match(TRACK, [ITEM, copy.deepcopy(ITEM)])[0], URL)

    def test_verified_isrc_can_resolve_different_metadata(self):
        track = dict(TRACK, title='Alternate title', isrcs=['GB1234567890'])
        self.assertEqual(select_match(track, [ITEM])[0], URL)

    def test_multi_artist_requires_full_credit(self):
        item = dict(ITEM, artists=[{'name': 'Artist'}, {'name': 'Guest'}])
        self.assertIsNone(select_match(TRACK, [item])[0])
        self.assertEqual(select_match(dict(TRACK, artist='Artist & Guest'), [item])[0], URL)

    def test_sync_preserve_metadata_dry_run_and_resume(self):
        class Client:
            calls = 0
            def search(self, track, market):
                self.calls += 1
                return URL, 'matched'
        with tempfile.TemporaryDirectory() as folder:
            paths = [Path(folder) / name for name in ['app.json', 'starter.json']]
            original = {'tracks': [TRACK], 'stations': [{'id': 'station'}]}
            for p in paths:
                p.write_text(json.dumps(original))
            client = Client()
            resolve(paths, client, 'FR', dry_run=True)
            self.assertEqual(client.calls, 1)
            self.assertEqual(json.loads(paths[0].read_text()), original)
            client = Client()
            resolve(paths, client, 'FR')
            self.assertEqual(client.calls, 1)
            for p in paths:
                result = json.loads(p.read_text())
                self.assertEqual(result['tracks'][0]['spotifyURL'], URL)
                self.assertEqual(result['stations'], original['stations'])
            resolve(paths, client, 'FR')
            self.assertEqual(client.calls, 1)

    def test_failure_does_not_partially_write_catalogue(self):
        class Client:
            def search(self, track, market):
                if track['id'] == 'second':
                    raise RuntimeError('failed')
                return URL, 'matched'
        with tempfile.TemporaryDirectory() as folder:
            p = Path(folder) / 'catalogue.json'
            original = json.dumps({'tracks': [TRACK, dict(TRACK, id='second', title='Other')]})
            p.write_text(original)
            with self.assertRaises(RuntimeError):
                resolve([p], Client(), 'FR')
            self.assertEqual(p.read_text(), original)

    def test_rate_limit_retries_and_auth_token_is_reused(self):
        error = HTTPError('https://api.spotify.com', 429, 'rate limited', {'Retry-After': '1'}, None)
        auth = io.BytesIO(json.dumps({'access_token': 'test-token', 'expires_in': 3600}).encode())
        def search_response():
            return io.BytesIO(json.dumps({'tracks': {'items': [ITEM], 'next': None}}).encode())
        with patch('resolve_spotify.urlopen', side_effect=[auth, error, search_response(), search_response()]) as request, patch('resolve_spotify.time.sleep') as sleep:
            client = Spotify('test-id', 'test-secret')
            self.assertEqual(client.search(TRACK, 'FR')[0], URL)
            self.assertEqual(client.search(TRACK, 'FR')[0], URL)
            sleep.assert_called_once_with(1)
            self.assertEqual(request.call_count, 4)
            self.assertIn('market=FR', request.call_args.args[0].full_url)


if __name__ == '__main__':
    unittest.main()
