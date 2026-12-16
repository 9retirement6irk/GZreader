#!/usr/bin/env python3
"""A stand-in network printer for tests: IPP over HTTP (RFC 8010/8011).

    mock_printer.py PORT [--formats image/jpeg,application/pdf] [--grey] [--no-scaling] [--keep DIR]

POST /ipp/print (or any path): Get-Printer-Attributes, Validate-Job, Print-Job,
Get-Job-Attributes. A job is "processing" when taken and "completed" the first
time it's asked about. Nothing is printed: each document is measured (and, with
--keep, saved in DIR as job-<id>.pdf or .jpg).

Test helpers (plain HTTP):
  GET  /__jobs     every job: id, name, user, format, attributes asked for, bytes,
                   what the document is (a JPEG's width, height and components; a
                   PDF's page count, page sizes in points and its images' sizes)
  POST /__set?accepting=0|1&state=3|4|5&reasons=a,b&fail=<ipp status hex>&end=7|8|9&formats=a,b
                   how the printer answers from now on (fail: Print-Job's status;
                   end: the state jobs finish in)
  POST /__reset    forget the jobs and settings
"""
import json
import re
import struct
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18631


def arg(name, default=None):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


DEFAULTS = {
    "formats": arg("--formats", "application/pdf,image/jpeg,image/pwg-raster,image/urf,application/octet-stream").split(","),
    "accepting": True, "state": 3, "reasons": ["none"], "fail": 0, "end": 9,
}
STATE = {"jobs": [], **json.loads(json.dumps(DEFAULTS))}

TAGS = {"integer": 0x21, "boolean": 0x22, "enum": 0x23, "range": 0x33, "text": 0x41, "name": 0x42, "keyword": 0x44,
        "uri": 0x45, "charset": 0x47, "language": 0x48, "mime": 0x49}


def enc_value(kind, v):
    if kind in ("integer", "enum"):
        return struct.pack(">i", v)
    if kind == "boolean":
        return b"\x01" if v else b"\x00"
    if kind == "range":
        return struct.pack(">ii", v[0], v[1])
    return v.encode() if isinstance(v, str) else v


def attr(name, kind, values):
    if not isinstance(values, list):
        values = [values]
    out = b""
    for i, v in enumerate(values):
        b = enc_value(kind, v)
        n = name.encode() if i == 0 else b""
        out += bytes([TAGS[kind]]) + struct.pack(">H", len(n)) + n + struct.pack(">H", len(b)) + b
    return out


def parse(data):
    """version, operation, request id, {group tag: {name: [values]}}, where the document starts."""
    version, op, rid = struct.unpack(">HHi", data[:8])
    i, groups, cur, last = 8, {}, None, None
    while i < len(data):
        tag = data[i]
        i += 1
        if tag == 0x03:
            break
        if tag < 0x10:
            cur = groups.setdefault(tag, {})
            continue
        nlen = struct.unpack(">H", data[i:i + 2])[0]
        name = data[i + 2:i + 2 + nlen].decode()
        i += 2 + nlen
        vlen = struct.unpack(">H", data[i:i + 2])[0]
        raw = data[i + 2:i + 2 + vlen]
        i += 2 + vlen
        if tag in (0x21, 0x23):
            val = struct.unpack(">i", raw)[0]
        elif tag == 0x22:
            val = raw == b"\x01"
        elif tag == 0x33:
            val = list(struct.unpack(">ii", raw))
        else:
            val = raw.decode("utf-8", "replace")
        if nlen:
            last = cur.setdefault(name, [])
        last.append(val)
    return version, op, rid, groups, i


def describe(doc, fmt):
    """What a document is, for the tests."""
    out = {"bytes": len(doc)}
    if doc[:2] == b"\xff\xd8":
        out["jpeg"] = jpeg_size(doc)
    if doc[:5] == b"%PDF-":
        pages = re.findall(rb"/Type\s*/Page\b[^>]*?/MediaBox\s*\[\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*\]", doc, re.S)
        images = []
        for m in re.finditer(rb"/Subtype\s*/Image[^>]*?/Width\s+(\d+)[^>]*?/Height\s+(\d+)[^>]*?/ColorSpace\s*/(\w+)[^>]*?/Length\s+(\d+)[^>]*?>>\s*stream\r?\n", doc, re.S):
            body = doc[m.end():m.end() + int(m.group(4))]
            images.append({"w": int(m.group(1)), "h": int(m.group(2)), "space": m.group(3).decode(),
                           "jpeg": jpeg_size(body) if body[:2] == b"\xff\xd8" else None})
        xref = re.search(rb"startxref\s+(\d+)\s+%%EOF\s*$", doc)
        out["pdf"] = {"pages": len(pages), "sizes": [[float(p[2]), float(p[3])] for p in pages], "images": images,
                      "xref_ok": bool(xref) and doc[int(xref.group(1)):int(xref.group(1)) + 4] == b"xref",
                      "objects_ok": pdf_offsets_ok(doc)}
    return out


def pdf_offsets_ok(doc):
    """Every entry of the cross-reference table points at its object."""
    m = re.search(rb"xref\n0 (\d+)\n", doc)
    if not m:
        return False
    n = int(m.group(1))
    at = m.end()
    for k in range(n):
        line = doc[at + 20 * k:at + 20 * k + 20]
        if len(line) != 20:
            return False
        if k == 0:
            continue
        off = int(line[:10])
        if not doc[off:].startswith(b"%d 0 obj" % k):
            return False
    return True


def jpeg_size(doc):
    i = 2
    while i + 9 < len(doc):
        if doc[i] != 0xFF:
            return None
        marker = doc[i + 1]
        if marker in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack(">HH", doc[i + 5:i + 9])
            return {"w": w, "h": h, "components": doc[i + 9]}
        i += 2 + struct.unpack(">H", doc[i + 2:i + 4])[0]
    return None


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reply(self, code, body, ctype="application/json"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)
        self.close_connection = True

    def do_GET(self):
        u = urlparse(self.path)
        if u.path == "/__jobs":
            return self.reply(200, {"jobs": STATE["jobs"]})
        self.reply(404, {})

    def do_POST(self):
        u = urlparse(self.path)
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n)
        if u.path == "/__reset":
            STATE.clear()
            STATE.update({"jobs": [], **json.loads(json.dumps(DEFAULTS))})
            return self.reply(200, {})
        if u.path == "/__set":
            q = parse_qs(u.query, keep_blank_values=True)
            if "accepting" in q:
                STATE["accepting"] = q["accepting"][0] == "1"
            if "state" in q:
                STATE["state"] = int(q["state"][0])
            if "reasons" in q:
                STATE["reasons"] = [r for r in q["reasons"][0].split(",") if r] or ["none"]
            if "fail" in q:
                STATE["fail"] = int(q["fail"][0] or "0", 16)
            if "end" in q:
                STATE["end"] = int(q["end"][0])
            if "formats" in q:
                STATE["formats"] = [f for f in q["formats"][0].split(",") if f]
            return self.reply(200, {})
        if self.headers.get("Content-Type") != "application/ipp":
            return self.reply(400, {"error": "not ipp"})
        try:
            _version, op, rid, groups, at = parse(data)
        except Exception:  # noqa: BLE001 (a test server: anything unreadable is a bad request)
            return self.reply(400, {"error": "unreadable"})
        ops = groups.get(1, {})
        head = attr("attributes-charset", "charset", "utf-8") + attr("attributes-natural-language", "language", "en")

        def answer(status, body=b""):
            return self.reply(200, struct.pack(">HHi", 0x0200, status, rid) + b"\x01" + head + body + b"\x03", "application/ipp")

        if "printer-uri" not in ops:
            return answer(0x0400)
        if op == 0x000B:
            colour = "--grey" not in sys.argv
            body = b"\x04" + attr("printer-name", "name", "mock") + attr("printer-info", "text", "Mock Printer")
            body += attr("printer-make-and-model", "text", "GZreader Mock 9000")
            body += attr("printer-state", "enum", STATE["state"]) + attr("printer-state-reasons", "keyword", STATE["reasons"])
            body += attr("printer-is-accepting-jobs", "boolean", STATE["accepting"])
            body += attr("document-format-supported", "mime", STATE["formats"])
            body += attr("media-supported", "keyword", ["na_letter_8.5x11in", "iso_a4_210x297mm", "na_legal_8.5x14in"])
            body += attr("media-default", "keyword", "na_letter_8.5x11in")
            # (a collection, as real printers send: readers must step over it)
            body += (b"\x34" + struct.pack(">H", 17) + b"media-col-default" + struct.pack(">H", 0)
                     + b"\x4a" + struct.pack(">H", 0) + struct.pack(">H", 10) + b"media-type"
                     + b"\x44" + struct.pack(">H", 0) + struct.pack(">H", 10) + b"stationery"
                     + b"\x37" + struct.pack(">H", 0) + struct.pack(">H", 0))
            body += attr("print-color-mode-supported", "keyword", ["monochrome", "color"] if colour else ["monochrome"])
            body += attr("color-supported", "boolean", colour)
            body += attr("sides-supported", "keyword", ["one-sided", "two-sided-long-edge", "two-sided-short-edge"])
            body += attr("copies-supported", "range", [[1, 99]])
            if "--no-scaling" not in sys.argv:
                body += attr("print-scaling-supported", "keyword", ["auto", "fill", "fit", "none"])
            return answer(0x0000, body)
        if op in (0x0002, 0x0004):
            fmt = (ops.get("document-format") or [""])[0]
            if not STATE["accepting"]:
                return answer(0x0506)
            if STATE["fail"]:
                return answer(STATE["fail"])
            if fmt not in STATE["formats"]:
                return answer(0x040A)
            if op == 0x0004:
                return answer(0x0000)
            doc = data[at:]
            job = {"id": len(STATE["jobs"]) + 1, "name": (ops.get("job-name") or [""])[0],
                   "user": (ops.get("requesting-user-name") or [""])[0], "format": fmt, "uri": ops["printer-uri"][0],
                   "asked": {k: v for k, v in groups.get(2, {}).items()}, "state": 5, "polls": 0, **describe(doc, fmt)}
            STATE["jobs"].append(job)
            if arg("--keep"):  # (to look at what was sent)
                ext = "pdf" if doc[:5] == b"%PDF-" else "jpg"
                with open("%s/job-%d.%s" % (arg("--keep"), job["id"], ext), "wb") as fh:
                    fh.write(doc)
            body = b"\x02" + attr("job-id", "integer", job["id"]) + attr("job-state", "enum", 5)
            body += attr("job-state-reasons", "keyword", "job-printing")
            return answer(0x0000, body)
        if op == 0x0009:
            jid = (ops.get("job-id") or [0])[0]
            job = next((j for j in STATE["jobs"] if j["id"] == jid), None)
            if not job:
                return answer(0x0406)
            job["polls"] += 1
            job["state"] = STATE["end"]
            reasons = {9: "job-completed-successfully", 8: "document-format-error", 7: "job-canceled-at-device"}[job["state"]]
            body = b"\x02" + attr("job-state", "enum", job["state"]) + attr("job-state-reasons", "keyword", reasons)
            body += attr("job-impressions-completed", "integer", 1 if job["state"] == 9 else 0)
            return answer(0x0000, body)
        return answer(0x0501)


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", PORT), H).serve_forever()
