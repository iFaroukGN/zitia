#!/usr/bin/env python3
"""Resolve catalogue Spotify links offline; uses only Python's standard library."""
import argparse
import base64
import json
import os
from pathlib import Path
import re
import sys
import time
import unicodedata
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CATALOGUES = [ROOT / 'ZiTiA-build/ZiTiA/gta-vi.json', ROOT / 'catalog/gta-vi.json']


def valid_url(value):
    return isinstance(value, str) and re.fullmatch(r'https://open\.spotify\.com/track/[A-Za-z0-9]{22}', value) is not None


def normalize(value):
    # Preserve version words (live, remix, remaster) so recordings aren't conflated.
    value = unicodedata.normalize('NFKD', value.casefold())
    return ''.join(c for c in value if c.isalnum() and not unicodedata.combining(c))


def select_match(track, items, incomplete=False):
    if incomplete:
        return None, 'too_many_results'
    isrcs = {s.upper() for s in track.get('isrcs', [])}
    candidates = []
    for item in items:
        if not valid_url(item.get('external_urls', {}).get('spotify')):
            continue
        if item.get('is_local') or item.get('is_playable') is False or item.get('restrictions'):
            continue
        if isrcs:
            matches = item.get('external_ids', {}).get('isrc', '').upper() in isrcs
        else:
            names = [a['name'] for a in item.get('artists', [])]
            credits = names if len(names) == 1 else [', '.join(names), ' & '.join(names), ' and '.join(names)]
            matches = (normalize(item['name']) == normalize(track['title'])
                       and normalize(track['artist']) in {normalize(s) for s in credits})
        if matches:
            candidates.append(item)
    if not candidates:
        return None, 'no_confident_match'
    # Reissues sharing an ISRC are the same recording. Distinct recordings need review.
    recordings = {c.get('external_ids', {}).get('isrc') or c['id'] for c in candidates}
    if len(recordings) > 1:
        return None, 'ambiguous_recordings'
    return candidates[0]['external_urls']['spotify'], 'matched'


class Spotify:
    def __init__(self, client_id, client_secret):
        self.basic = base64.b64encode(f'{client_id}:{client_secret}'.encode()).decode()
        self.token = None
        self.expires_at = 0

    def request(self, url, data=None, headers=None):
        for attempt in range(4):
            try:
                with urlopen(Request(url, data=data, headers=headers or {}), timeout=30) as response:
                    return json.load(response)
            except HTTPError as error:
                if error.code == 429 and attempt < 3:
                    delay = max(1, int(error.headers.get('Retry-After', '1')))
                    if delay > 60:
                        raise RuntimeError('Spotify rate limit exceeds 60s; rerun later.') from None
                    time.sleep(delay)
                    continue
                if error.code >= 500 and attempt < 3:
                    time.sleep(2 ** attempt)
                    continue
                # Never print request headers or authentication response bodies.
                raise RuntimeError(f'Spotify HTTP {error.code}; check credentials, app access, or quota.') from None

    def search(self, track, market):
        if time.monotonic() >= self.expires_at:
            auth = self.request('https://accounts.spotify.com/api/token',
                                data=urlencode({'grant_type': 'client_credentials'}).encode(),
                                headers={'Authorization': f'Basic {self.basic}',
                                         'Content-Type': 'application/x-www-form-urlencoded'})
            self.token = auth['access_token']
            self.expires_at = time.monotonic() + max(0, auth['expires_in'] - 60)
        if track.get('isrcs'):
            queries = ['isrc:' + s for s in track['isrcs']]
        else:
            title = track['title'].replace('"', ' ')
            artist = track['artist'].replace('"', ' ')
            queries = [f'track:"{title}" artist:"{artist}"']
        items, incomplete = [], False
        for query in queries:
            result = self.request('https://api.spotify.com/v1/search?' + urlencode({
                'q': query, 'type': 'track', 'market': market, 'limit': 10}),
                headers={'Authorization': f'Bearer {self.token}'})['tracks']
            items.extend(result['items'])
            incomplete = incomplete or bool(result.get('next'))
        return select_match(track, items, incomplete)


def write_json(path, data):
    # Replace each file atomically after all searches succeed.
    temporary = path.with_name(path.name + '.tmp')
    try:
        temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def resolve(paths, client, market, limit=None, dry_run=False):
    documents = [(path, json.loads(path.read_text(encoding='utf-8'))) for path in paths]
    report, cache, processed = [], {}, 0
    for path, document in documents:
        for track in document['tracks']:
            if valid_url(track.get('spotifyURL')):
                status, url = 'existing', track['spotifyURL']
            elif track.get('artistCreditType') in ('composer', 'not_credited') and not track.get('isrcs'):
                status, url = 'performer_not_verified', None
            else:
                key = (track['title'], track['artist'], tuple(sorted(track.get('isrcs', []))))
                if key not in cache:
                    if limit is not None and processed >= limit:
                        continue
                    cache[key] = client.search(track, market)
                    processed += 1
                url, status = cache[key]
                if url:
                    track['spotifyURL'] = url
            report.append({'catalogue': str(path.relative_to(ROOT)) if path.is_relative_to(ROOT) else str(path),
                           'id': track['id'], 'status': status, 'spotifyURL': url})
    if not dry_run:
        for path, document in documents:
            write_json(path, document)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--catalogue', type=Path, action='append', help='Repeat for multiple catalogues; defaults to app and starter catalogues.')
    parser.add_argument('--market', required=True, help='Two-letter Spotify market, e.g. FR or US.')
    parser.add_argument('--limit', type=int, help='Maximum unique track searches in this run.')
    parser.add_argument('--dry-run', action='store_true', help='Search and report without changing catalogues.')
    parser.add_argument('--report', type=Path, default=ROOT / 'catalog/spotify-link-report.json')
    args = parser.parse_args()
    if not re.fullmatch('[A-Za-z]{2}', args.market) or (args.limit is not None and args.limit < 1):
        parser.error('Use a two-letter market and a positive limit.')
    client_id, secret = os.getenv('SPOTIFY_CLIENT_ID'), os.getenv('SPOTIFY_CLIENT_SECRET')
    if not client_id or not secret:
        parser.error('Set SPOTIFY_CLIENT_ID and SPOTIFY_CLIENT_SECRET in your shell environment; never put them in the app.')
    paths = [p.resolve() for p in (args.catalogue or DEFAULT_CATALOGUES)]
    if args.report.resolve() in paths:
        parser.error('Report must not overwrite a catalogue.')
    try:
        report = resolve(paths, Spotify(client_id, secret), args.market.upper(), args.limit, args.dry_run)
        write_json(args.report, {'market': args.market.upper(), 'dryRun': args.dry_run, 'tracks': report})
    except (OSError, ValueError, KeyError, RuntimeError) as error:
        print(f'Resolution failed: {error}', file=sys.stderr)
        return 1
    counts = {status: sum(row['status'] == status for row in report) for status in sorted({row['status'] for row in report})}
    print(json.dumps(counts))
    print(f'Report: {args.report}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
