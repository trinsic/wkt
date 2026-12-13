# wkt-six

A single-page **OpenStreetMap WKT Playground**: draw or paste polygons,
save them to a shared Supabase-backed shape library, share them as links,
and export a labeled map image + WKT to a Word document.

No build step, no framework — one `index.html`, pinned CDN dependencies,
Supabase for auth + storage.

## Features

- Draw polygons on an OpenStreetMap map, or paste WKT (`EPSG:4326`).
- Antimeridian-aware: shapes crossing ±180° plot correctly; WKT is stored
  in the continuous frame it was drawn or pasted in (longitudes may run
  past ±180, e.g. −185.3 ≡ 174.7°E).
- Shared cloud shape library (Supabase + realtime updates across browsers).
- Shareable links: shape + label travel in the URL fragment (never sent to
  any server).
- Word export: map snapshot (via html2canvas), label and WKT in a `.docx`.
  The export libraries load on first use instead of at page load.
- Location search with an as-you-type autocomplete dropdown (Photon,
  komoot's OSM-based geocoder — keyless, keyboard-navigable, biased toward
  the part of the map you're looking at).
- Shape attribution and history: every card shows who created a shape and
  who last edited it, when — rendered in New Zealand civil time
  (NZST/NZDT-aware). A per-shape History dropdown lists every past version
  and can restore any of them; restores are recorded as ordinary edits.
  Revision entries are written only by server triggers and are read-only
  through the API; deleting a shape deletes its history.

## Coordinate convention (antimeridian)

WKT in this app uses the **continuous ("unwrapped") longitude convention**,
matching the team's drawing tool (the
[openstreetmap-wkt-playground](https://clydedacruz.github.io/openstreetmap-wkt-playground/)):
shapes near the antimeridian keep longitudes outside `[-180, 180]` — for
example Auckland suburbs appear as `−185.3` instead of `174.7°E`. Both
numbers name the same meridian; only the frame differs.

The rules the app follows:

- **Frame comes from the first vertex** of the ring; the rest follows by
  continuity. The map view defaults to the Pacific/antimeridian frame, so
  shapes drawn around New Zealand land on `−185.x` the same way the
  playground produces them.
- **What you paste is what gets stored** — the app never rewrites
  longitudes into `[-180, 180]`. A colleague's `−185`-style WKT plots,
  edits and re-saves in the same frame.
- Drawing/plotting keeps the shape in its own world copy and moves the
  *view* to it; panning across the date line naturally flips the frame for
  subsequent draws, just like any continuous-coordinate tool.

Converting for other consumers (GeoJSON RFC 7946, plain PostGIS `geometry`
math) — wrap on export:

```
lon < −180 → lon + 360        lon > 180 → lon − 360
```

Historical rows that mixed frames inside one ring (one vertex wrapped, the
rest unwrapped) still plot correctly, but editing and re-saving them
unifies the ring to the first vertex's frame. Rows are not migrated
automatically.

## Setup

### 1. Create the Supabase project

1. Create a project at [supabase.com](https://supabase.com).
2. Open **SQL Editor** and run the whole [`rls-policies.sql`](rls-policies.sql)
   file. It creates the `shapes` table, **enables Row Level Security**, adds
   the shared-editable policy (every signed-in user can read and write all
   shapes) and registers the table for realtime.
3. **Authentication → Providers → Email**: sign-ups are **disabled** by this
   app's model — create the authorized accounts yourself under
   **Authentication → Users → Add user** (email + password). Anyone without
   an account — including anyone who only has the public anon key — can do
   nothing with the database once RLS is on.
4. Copy **Project URL** and the **anon/public key**
   (Settings → API; the anon key, *not* the service-role key).

> **RLS is not optional.** The anon key ships inside `index.html` and is
> public by design; Row Level Security is the actual security boundary.
> Without it, anyone on the internet can read and rewrite your shape table.
> Run `rls-policies.sql` before making the site public.

### 2. Configure `index.html`

Edit the two constants at the top of the script:

```js
const SUPABASE_URL = 'https://<project-ref>.supabase.co';
const SUPABASE_ANON_KEY = '<anon-public-key>';
```

### 3. Host it

It is a static file — GitHub Pages, Netlify, S3, nginx all work:

```bash
# GitHub Pages example
git init && git add index.html README.md rls-policies.sql
git commit -m "wkt-six"
git branch -M main
git remote add origin https://github.com/<you>/wkt-six.git
git push -u origin main
# then: Settings -> Pages -> deploy from main /
```

## Security model

| Layer | Mechanism |
| --- | --- |
| Database access | Row Level Security: **all four operations require a signed-in user**; anonymous requests return nothing. All signed-in users share one editable shape set (chosen deliberately — accounts are operator-invited). |
| Secrets | Only the *anon* key is in the client, which Supabase designs to be public **given** RLS. The service-role key never appears here. |
| Supply chain | Every CDN script/style is **pinned to an exact version** and carries a **Subresource Integrity** hash (`integrity` + `crossorigin`). The floating `@2` supabase tag was replaced with a pinned exact version for exactly this reason. |
| Content injection | A `Content-Security-Policy` meta tag allows scripts only from the two pinned CDNs **plus the inline app script pinned by its SHA-384 hash**. All event handlers are wired with `addEventListener`, so no inline handlers exist to exploit. |
| Clickjacking | Serve the HTTP header `Content-Security-Policy: frame-ancestors 'none'` if your host allows custom headers (meta tags cannot enforce it). |
| XSS | The app never uses `innerHTML`; all dynamic DOM uses `createElement`/`textContent`. Share-link payloads are decoded into form fields and parsed as geometry, never as markup. |
| Export canvas | The OSM tile source uses `crossOrigin: 'anonymous'` and html2canvas runs with `useCORS: true`, so the canvas stays untainted and export works without leaking cross-origin pixels. |

Trust-model note: by design, **every signed-in user can edit or delete every
shape** (last write wins). That is appropriate for a small invited team; if
you need per-user ownership instead, add a `user_id uuid default auth.uid()`
column and change the policy's `using (true)` to `using (user_id = auth.uid())`.
Shape attribution therefore also shows each member's account email to other
members — fine for an invited team; keep that in mind when choosing
account addresses.

## Base map tiles & usage policy

The official OpenStreetMap tile service (`tile.openstreetmap.org`) is a
community resource meant for light, interactive browser use. It auto-blocks
(HTTP 403, "tile usage policy") traffic it considers abusive. The most
common triggers:

- **No HTTP Referer** — pages opened from `file://`, or embedded where the
  Referer is stripped. This is easy to hit with a single-file app like this
  one, so don't double-click `index.html` for real use.
- **Volume** — heavy pan/zoom from one IP (an office behind NAT is one IP),
  scripted or bulk fetching.
- **Use as an application asset** rather than a hosted web page.

Blocks are per-IP, applied automatically, and usually **expire on their own**
within hours to days; the block page lists how to appeal. Fix the cause
first, or it comes straight back.

This app therefore defaults to the **FOSSGIS community server**
(`tile.openstreetmap.de`), which serves the standard OSM cartography and
exists precisely for applications that cannot use the main tile server. It
also sends the CORS headers the Word-export map snapshot needs.
OpenLayers renders each provider's required attribution automatically in
the bottom-right corner.

| `TILE_PROVIDER` (top of the script) | Tiles | Notes |
| --- | --- | --- |
| `'osm-de'` (default) | FOSSGIS `tile.openstreetmap.de` | Standard OSM look; community-run — be gentle. |
| `'esri'` | Esri World Topo | Robust commercial CDN, different cartography; respect Esri's terms of use. |
| `'osm'` | Official `tile.openstreetmap.org` | Light use only, from an https origin that sends a Referer. |

> CARTO's keyless basemap endpoints were retired — without an API key they
> now return "API KEY REQUIRED" placeholder tiles — so a keyless CARTO
> option is no longer included. If you register a key with a provider
> (CARTO, Stadia Maps, MapTiler, …), add an entry to `TILE_PROVIDERS` and
> its host to the CSP `img-src`.

Always host the page on a real `https://` origin. The app shows an amber
warning banner when it detects the page is not running from an http(s)
origin (local file, embedded preview, …).

## Maintaining dependencies

All libraries are pinned. To upgrade one:

1. Download the new exact-version file from its CDN.
2. Compute its integrity hash and update both the `integrity` attribute (or
   the entry in `exportLibrarySources`) and, if changed, the CSP hash:

   ```powershell
   # PowerShell: SHA-384 of the file body, base64 encoded
   $sha = [System.Security.Cryptography.SHA384]::Create()
   'sha384-' + [Convert]::ToBase64String(
     $sha.ComputeHash([System.IO.File]::ReadAllBytes('.\new-file.js')))
   ```
3. **Editing the inline `<script>` at all** invalidates the CSP hash for it.
   Re-extract everything between `<script>` and `</script>`, hash it the same
   way, and update the `'sha384-…'` inside the `Content-Security-Policy` meta.
4. Reload with the browser console open: an SRI or CSP mismatch shows up as
   an immediate console error and the app fails loudly rather than silently.

Currently pinned: `ol@7.3.0`, `@supabase/supabase-js@2.120.0`,
`html2canvas@1.4.1`, `docx@8.2.3`. Files are saved as downloads via the
native `a[download]` + object URL mechanism (no FileSaver dependency).

## Files

| File | Purpose |
| --- | --- |
| `index.html` | The entire application (markup, styles, logic). |
| `rls-policies.sql` | Idempotent SQL: table, RLS enablement, shared-edit policy, realtime publication, verification steps. |
| `README.md` | This file. |

## Known limitations

- Concurrent edits to the same shape are last-write-wins (no conflict UI).
- `GEOMETRYCOLLECTION` displays but is rejected on save — the display-only
  antimeridian handling does not round-trip it safely. Supported: Point,
  MultiPoint, LineString, MultiLineString, Polygon, MultiPolygon (≤ 100,000
  characters of WKT).
- Address autocomplete uses the public Photon instance
  (`photon.komoot.io`): requests are debounced (300 ms), need 3+ characters,
  and a newer keystroke aborts the in-flight one. Heavy use should
  self-host Photon per its fair-use guidance. The public Nominatim instance
  is deliberately not used — its usage policy forbids autocomplete-style
  querying.
- No automated tests; manual verification is listed inside
  `rls-policies.sql` and the browser console is the smoke test.

## License

None yet — add a `LICENSE` if you intend others to reuse this.
