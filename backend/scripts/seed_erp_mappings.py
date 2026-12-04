"""Preview or apply the academic ERP mappings through the administrator API."""

import argparse
import csv
import getpass
import json
import sys
from dataclasses import dataclass
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener


TIERS = range(1, 5)
MANIFEST = Path(__file__).with_name('erp_mapping_seed.csv')
MAPPINGS_PATH = '/api/v1/admin/erp-mappings'


@dataclass(frozen=True)
class Approval:
    tier: int
    source_code: str
    corporate_code: str
    expected_revision: int | None

    def payload(self):
        return {
            'source_code': self.source_code,
            'corporate_code': self.corporate_code,
            'expected_revision': self.expected_revision,
        }


def load_manifest():
    with MANIFEST.open(newline='', encoding='utf-8') as manifest:
        rows = list(csv.DictReader(manifest))
    codes = {row['corporate_code'] for row in rows}
    sources = {row[f'tier_{tier}'] for row in rows for tier in TIERS}
    if len(rows) != 44 or len(codes) != 44 or len(sources) != 176 or '' in codes or '' in sources:
        raise ValueError('The seed manifest must define 44 corporate codes and 176 distinct source codes.')
    return rows


def plan_approvals(manifest, accounts, tiers):
    active = {account['account_code'] for account in accounts if account['active']}
    missing = {row['corporate_code'] for row in manifest} - active
    if missing:
        raise ValueError(f'Missing or inactive corporate accounts: {", ".join(sorted(missing))}.')

    approvals = []
    for tier in TIERS:
        mappings = tiers[tier]['mappings']
        by_source = {row['source_code']: row for row in mappings}
        by_destination = {}
        for row in mappings:
            by_destination.setdefault(row['corporate_code'], []).append(row)

        for row in manifest:
            destination = row['corporate_code']
            existing = by_destination.get(destination, ())
            if any(mapping['revision'] > 0 for mapping in existing):
                continue
            default_source = row[f'tier_{tier}']
            pending = next((item for item in existing if item['source_code'] == default_source), None)
            if pending is None and len(existing) == 1:
                pending = existing[0]
            if pending is None and existing:
                raise ValueError(f'Tier {tier}: choose among existing pending sources for {destination} in ERP Mapping.')
            if pending is not None:
                source = pending['source_code']
                if not source or source != source.strip(' ') or len(source.encode('utf-8')) > 128 or any(
                    ord(char) < 32 or 127 <= ord(char) <= 159 for char in source
                ):
                    raise ValueError(f'Tier {tier}: the existing source for {destination} requires manual review.')
                approvals.append(Approval(tier, source, destination, 0))
                continue
            if default_source in by_source:
                raise ValueError(f'Tier {tier}: seed source {default_source} already points to another destination.')
            approvals.append(Approval(tier, default_source, destination, None))
    return approvals


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_args, **_kwargs):
        return None


class Api:
    def __init__(self, url):
        origin = urlsplit(url)
        if (origin.scheme not in ('https', 'http') or not origin.hostname or origin.username is not None
                or origin.query or origin.fragment or origin.path not in ('', '/')
                or (origin.scheme == 'http' and origin.hostname not in ('localhost', '127.0.0.1', '::1'))):
            raise ValueError('Use an HTTPS FastAPI origin or HTTP on loopback.')
        self.origin = url.rstrip('/')
        self.opener = build_opener(ProxyHandler({}), NoRedirect())
        self.token = None

    def request(self, path, payload=None):
        headers = {'Accept': 'application/json', 'Cache-Control': 'no-store'}
        body = None
        if self.token:
            headers['Authorization'] = f'Bearer {self.token}'
        if payload is not None:
            headers['Content-Type'] = 'application/json'
            body = json.dumps(payload).encode()
        try:
            with self.opener.open(Request(self.origin + path, body, headers), timeout=20) as response:
                return json.load(response)
        except HTTPError as error:
            raise ValueError(f'{path} returned HTTP {error.code}.') from None
        except URLError:
            raise ValueError(f'Could not connect to {self.origin}.') from None

    def snapshot(self):
        accounts = self.request('/api/v1/accounting/corporate-accounts')
        tiers = {tier: self.request(f'{MAPPINGS_PATH}/{tier}') for tier in TIERS}
        return accounts, tiers


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--api-url', default='http://127.0.0.1:8000', help='FastAPI origin')
    parser.add_argument('--username', required=True, help='Approved OneLedger administrator')
    parser.add_argument('--apply', action='store_true', help='Approve the planned mappings. Default is a read-only preview.')
    args = parser.parse_args()
    completed = 0
    try:
        manifest = load_manifest()
        api = Api(args.api_url)
        api.token = api.request('/api/v1/auth/login', {
            'username': args.username, 'password': getpass.getpass('OneLedger administrator password: '),
        })['access_token']
        accounts, tiers = api.snapshot()
        approvals = plan_approvals(manifest, accounts, tiers)
        already_approved = len(manifest) * len(TIERS) - len(approvals)
        to_approve = sum(item.expected_revision == 0 for item in approvals)
        print(f'{already_approved} covered, {to_approve} pending approvals, {len(approvals) - to_approve} creates.')
        for item in approvals:
            action = 'Approve pending' if item.expected_revision == 0 else 'Create'
            print(f'Tier {item.tier} | {action} | {item.source_code} -> {item.corporate_code}')
        if not args.apply:
            return 0
        if approvals and not all(tier['approvals_enabled'] for tier in tiers.values()):
            raise ValueError('Enable mapping approvals before applying the seed.')
        for item in approvals:
            try:
                api.request(f'{MAPPINGS_PATH}/{item.tier}/approvals', item.payload())
            except ValueError as error:
                raise ValueError(f'Tier {item.tier}, source {item.source_code}: {error}') from None
            completed += 1
        if plan_approvals(manifest, *api.snapshot()):
            raise ValueError('Verification found uncovered accounts. Review a fresh preview before retrying.')
        print(f'All 176 tier/account pairs have approved coverage. {completed} approvals recorded by this run.')
        return 0
    except (OSError, ValueError) as error:
        print(f'Seed stopped after {completed} confirmed approvals. {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
