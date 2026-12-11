#!/usr/bin/env python3
"""Report allowlisted HTTP diagnostics for a credential-free Apps Script probe."""
import getpass
import http.client
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener
import json
import re
from urllib.parse import urljoin, urlsplit



class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def probe(endpoint, query, method, body=None):
    stage = 'capability' if method == 'GET' else 'snapshot route'
    target = endpoint + '?' + query
    opener = build_opener(NoRedirect)
    for hop in range(2):
        reply = None
        try:
            headers = {'Content-Type': 'text/plain; charset=utf-8'} if body else {}
            request = Request(target, data=body.encode() if body else None,
                              headers=headers, method=method)
            try:
                reply = opener.open(request, timeout=20)
            except HTTPError as response:
                reply = response
            mime = reply.headers.get('Content-Type', '').split(';', 1)[0].lower()
            mime = mime if mime in {'application/json', 'text/plain', 'text/html'} else 'other'
            print(f'{stage}: {method}, HTTP {reply.status}, MIME {mime}')
            if reply.status in {301, 302, 303, 307, 308}:
                redirect = urlsplit(urljoin(target, reply.headers.get('Location', '')))
                if redirect.hostname == 'accounts.google.com':
                    return 'Google sign-in redirect'
                if (hop == 0 and reply.status in {302, 303}
                        and redirect.scheme == 'https'
                        and redirect.hostname == 'script.googleusercontent.com'
                        and redirect.port in {None, 443} and not redirect.username):
                    print(f'{stage}: Google ContentService redirect')
                    target, method, body = redirect.geturl(), 'GET', None
                    continue
                return 'unexpected redirect'
            if reply.status != 200:
                return 'HTTP error'
            response = reply.read(1025).strip()
            if response in {b'ok:snapshot-v3', b'ok:post-v1', b'ok'}:
                return response.decode('ascii')
            if mime == 'text/html' or response.lower().startswith((b'<!doctype html', b'<html')):
                return 'HTML response'
            try:
                if json.loads(response) == {'status': 'invalid'}:
                    return 'status=invalid (expected for empty request)'
            except (ValueError, RecursionError):
                pass
            return 'unexpected response'
        except URLError as error:
            return 'timeout' if isinstance(error.reason, TimeoutError) else 'connection failure'
        except TimeoutError:
            return 'timeout'
        except (ValueError, OSError, http.client.HTTPException) as error:
            return f'connection or HTTP failure ({type(error).__name__})'
        finally:
            if reply is not None:
                reply.close()
    return 'unexpected redirect'


def main():
    endpoint = getpass.getpass('Authorized Apps Script /exec URL: ').strip()
    if not re.fullmatch(r'https://script\.google\.com/macros/s/[A-Za-z0-9_-]+/exec', endpoint):
        raise SystemExit('Use the HTTPS Web App URL ending in /exec.')
    print('Capability result:', probe(endpoint, 'action=test&client=3', 'GET'))
    print('Snapshot route result:', probe(endpoint, 'action=snapshot_v3', 'POST', '{}'))


if __name__ == '__main__':
    main()
