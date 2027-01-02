"""Review old GZreader freeze states on a trusted admin host. Never ship this on a reader.

Set TIANJI_BASE_URL (HTTPS instance root), TIANJI_WORKSPACE_ID and TIANJI_API_KEY
in the environment. Run python3 -I tools/gzreader/resolve_freeze.py CHANNEL_ID.
Compare the listed state with the later recovery or startup in that channel.
Repeat with --resolve STATE_ID UPDATED_AT to close just the reviewed revision.
No changes are made without --resolve. This does not clear or archive events.
"""
import argparse
import http.client
import json
import os
import re
from urllib.parse import urlsplit


def request(path, payload=None):
    url = urlsplit(os.environ["TIANJI_BASE_URL"])
    if url.scheme != "https" or not url.hostname or url.username or url.query or url.fragment:
        raise ValueError("Expected an HTTPS instance root")
    conn = http.client.HTTPSConnection(url.hostname, url.port, timeout=25)
    try:
        conn.request("POST" if payload else "GET", url.path.rstrip("/") + "/open/" + path,
                     json.dumps(payload) if payload else None, headers={
                         "Authorization": "Bearer " + os.environ["TIANJI_API_KEY"],
                         "Content-Type": "application/json"})
        res = conn.getresponse()
        if res.status != 200:
            raise SystemExit("Tianji returned HTTP %d" % res.status)
        return json.load(res)
    finally:
        conn.close()


def review(workspace, channel, resolve=None, api=request):
    if not all(re.fullmatch(r"[a-zA-Z0-9_-]+", part) for part in (workspace, channel)):
        raise ValueError("Invalid workspace or channel")
    root = "workspace/%s/feed/" % workspace
    states = api(root + "state/all?channelId=%s&limit=100" % channel)
    for state in states:
        if (state["channelId"] != channel or state["source"] != "gzreader"
                or state["status"] != "Ongoing" or "freeze" not in state["tags"]
                or not state["eventId"].startswith("gzreader-frozen-")):
            continue
        revision = [state["id"], state["updatedAt"]]
        if resolve is None:
            print(*revision)
        elif revision == resolve:
            result = api(root + channel + "/state/resolve", {"stateId": state["id"]})
            if (result["id"] != state["id"] or result["channelId"] != channel
                    or result["status"] != "Resolved"):
                raise ValueError("Unconfirmed resolution")
            print("Resolved reviewed freeze")
            return
    if resolve is not None:
        raise ValueError("No matching ongoing freeze or the state changed. Review again.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("channel")
    parser.add_argument("--resolve", nargs=2, metavar=("STATE_ID", "UPDATED_AT"))
    args = parser.parse_args()
    try:
        review(os.environ["TIANJI_WORKSPACE_ID"], args.channel, args.resolve)
    except (KeyError, ValueError, TypeError, OSError, http.client.HTTPException):
        raise SystemExit("Could not confirm the reviewed state. Check configuration and list states again.")
