"""Bounded retries for transient errors fetching pinned build inputs."""
from time import sleep
from urllib.error import HTTPError, URLError
from urllib.request import urlopen


def read_url(url):
    for delay in (1, 2, 4, 8, None):
        try:
            with urlopen(url, timeout=30) as response:
                return response.read()
        except HTTPError as error:
            if error.code not in (429, 500, 502, 503, 504) or delay is None:
                raise
        except (URLError, TimeoutError, ConnectionError):
            if delay is None:
                raise
        sleep(delay)
