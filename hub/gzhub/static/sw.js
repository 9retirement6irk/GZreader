// GZreader hub: the worker of the hub's pages when they're added to a phone's home screen (gzhub/webapp.py).
// It keeps nothing: the hub's pages are each person's own and change all the time, and every one is sent "no-store".
// All it does is answer a page asked for while the hub can't be reached with a line that says so, in place of the
// browser's own error. Requests the pages' scripts make, and forms being sent, are left alone.
"use strict";

var OFFLINE = "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>GZreader hub</title>" +
  "<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#faf1e4;color:#2e211b;" +
  "font:17px/1.5 Georgia,serif;text-align:center}main{padding:24px;max-width:28em}h1{font-size:22px}" +
  "a{display:inline-block;margin-top:12px;padding:10px 22px;border-radius:10px;background:#3d2b22;color:#faf1e4;text-decoration:none;font-weight:700}" +
  "@media(prefers-color-scheme:dark){body{background:#241a15;color:#f3e6d3}a{background:#f0c987;color:#241a15}}</style></head>" +
  "<body><main><h1>The hub can't be reached</h1><p>Check that this phone is online and can reach your hub, then try again.</p>" +
  "<p><a href=\"\">Try again</a></p></main></body></html>";

self.addEventListener("install", function () { self.skipWaiting(); });
self.addEventListener("activate", function (e) { e.waitUntil(self.clients.claim()); });
self.addEventListener("fetch", function (e) {
  if (e.request.mode !== "navigate" || e.request.method !== "GET") return;
  e.respondWith(fetch(e.request).catch(function () {
    return new Response(OFFLINE, { status: 503, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
  }));
});
