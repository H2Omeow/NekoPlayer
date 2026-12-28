"""Download pinned build inputs with retries, and check them.

GitHub's release CDN occasionally answers 5xx or drops a connection. These
files are only needed once per job, so a few retries turn a flaky network into
a successful build.
"""

import hashlib
import http.client
import shutil
import time
import urllib.error
import urllib.request
from pathlib import Path

# Seconds to wait before attempts 2..7.
RETRY_DELAYS = (10, 30, 60, 120, 180, 300)


def fetch(url, destination, timeout=90, delays=RETRY_DELAYS):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(destination.name + ".part")
    last = None
    for delay in (0,) + tuple(delays):
        if delay:
            time.sleep(delay)
        try:
            with urllib.request.urlopen(url, timeout=timeout) as incoming:
                with temporary.open("wb") as outgoing:
                    shutil.copyfileobj(incoming, outgoing)
                    received = outgoing.tell()
                # A connection that is cut off looks like the end of the file to copyfileobj.
                expected = incoming.headers.get("Content-Length")
                if expected is not None and received != int(expected):
                    raise http.client.IncompleteRead(b"", int(expected) - received)
            temporary.replace(destination)
            return destination
        except urllib.error.HTTPError as error:
            last = error
            # Client errors will not heal by retrying.
            if error.code < 500 and error.code != 429:
                raise
        except (urllib.error.URLError, http.client.HTTPException,
                ConnectionError, TimeoutError, OSError) as error:
            last = error
        finally:
            temporary.unlink(missing_ok=True)
    raise last


def fetch_verified(url, destination, sha256):
    """Fetch a file unless it is already there. A wrong one is deleted, so that the next run starts over."""
    destination = Path(destination)
    if not destination.exists():
        fetch(url, destination)
    with destination.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != sha256:
        destination.unlink()
        raise ValueError(f"Checksum mismatch: {url}")
    return destination
