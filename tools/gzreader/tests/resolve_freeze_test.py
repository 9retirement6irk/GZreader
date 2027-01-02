"""No network. Exercise the admin tool against the expected API shapes."""
import runpy
from pathlib import Path

review = runpy.run_path(str(Path(__file__).resolve().parents[1] / "resolve_freeze.py"))["review"]
state = dict(channelId="feed1", source="gzreader", status="Ongoing", tags=["freeze"],
             id="incident", eventId="gzreader-frozen-reader", updatedAt="now")
writes = []


def api(path, payload=None):
    if payload is None:
        assert path == "workspace/ws/feed/state/all?channelId=feed1&limit=100"
        return [state]
    writes.append((path, payload))
    return dict(state, status="Resolved")


review("ws", "feed1", api=api)
for field, bad in [("channelId", "other"), ("source", "app"), ("eventId", "unrelated"),
                   ("status", "Resolved"), ("updatedAt", "later"), ("tags", [])]:
    before = state[field]
    state[field] = bad
    try:
        review("ws", "feed1", ["incident", "now"], api)
    except ValueError:
        pass
    else:
        raise AssertionError("resolved a different state")
    state[field] = before
assert not writes
review("ws", "feed1", ["incident", "now"], api)
assert writes == [("workspace/ws/feed/feed1/state/resolve", {"stateId": "incident"})]
print("Freeze state resolution tests passed")
