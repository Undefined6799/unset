---
id: npm-registry-answers-attestations-with-ok
type: pitfall
status: current
areas: ["[[ci]]"]
summary: "npm's CDN can hold the text OK where an attestation document belongs; no retry helps, and we keep no store."
code: [.github/workflows/ci.yml]
sources: [https://github.com/npm/pacote/blob/v21.5.1/lib/registry.js, https://github.com/npm/cli/blob/v11.20.0/lib/utils/verify-signatures.js, https://github.com/npm/make-fetch-happen/blob/v15.0.6/lib/remote.js, https://github.com/npm/make-fetch-happen/blob/v15.0.6/lib/cache/entry.js]
importance: normal
related: []
replaced_by: null
tags: [pitfall, ci]
checked: 2026-11-30
---
**What happened.** On 2026-11-24 the `audit` job failed on pull requests that change no dependency, four times for
axe-core@4.14.0 (03:27Z, 03:55Z, 06:25Z, 06:55Z; runs 45319489432, 45322730409, 45340195607, 45343558020) and then
for playwright@1.64.1 (about 07:29Z, #2029):

    npm error code FETCH_ERROR
    npm error invalid json response body at https://registry.npmjs.org/-/npm/v1/attestations/axe-core@4.14.0
    reason: Unexpected token 'O', "OK

**The cause, measured.** registry.npmjs.org's CDN held a wrong stored object for single attestation addresses at
single locations. Seen from a cloud session served by location ORD at 07:31Z:

    GET /-/npm/v1/attestations/playwright@1.64.1
    200, content-type: text/plain, cf-cache-status: HIT, age: 42690,
    last-modified: Mon, 23 Nov 2026 19:39:07 GMT, cache-control: public, max-age=31557600, body "OK\r\n"

A `HEAD` for the same address was not served from the cache (`cf-cache-status: DYNAMIC`) and said
`content-type: application/json`, so the origin was right and the stored object wrong. Neighbouring addresses were
correct at the same location. A runner that reaches such a location gets the bad answer every time; others pass.
Other projects reported the same publicly.

**Nothing a client does gets past it.** Tried against the stored object: `cache-control: no-cache`, `pragma`,
`max-age=0`, other `accept` and `accept-encoding` values, `if-none-match`, `range`, a cookie, an `authorization`
header, a query string, an encoded `@`. All returned the same `OK`. A bounded retry ran for real on #2027 (three
attempts in 2 minutes 13 seconds, each retry with an empty npm cache) and did not recover. Moving one package to
another version only steps around that one address.

**Why npm stops.** npm 11.20.0 (Node 26.12.0) reads attestations in pacote 21.5.1 `lib/registry.js:233-239`, which
parses any answer below 400 as JSON. make-fetch-happen 15.0.6 `lib/remote.js:87-113` retries network errors and
408, 420, 429 and 5xx only. npm verified nothing in such a run, so the red check is the right result.

**How it ended.** On npm's side, with no change here. At ORD the bad playwright object had been replaced by
2026-11-25 11:05Z (the new object's `last-modified`). On 2026-11-30 all 625 attestation addresses of `main`'s
lockfile answered correctly there: 241 documents, 384 proper 404s.

**What we did not do, and must not do next time.**
- *A retry.* It does not get past the stored object, and a retry that could would hide a real failure.
- *Turning the failure into a warning.* That switches the check off exactly when nothing was verified.
- *Keeping attestation documents between runs.* #2027 built it: the documents of a green run kept in an Actions
  cache, pruned to attestation addresses, replayed by npm's own cache (the registry serves a document with
  `cache-control: public, max-age=31557600`). It worked in two real runs and was withdrawn, for three reasons.
  It gives up freshness: a run no longer asks the registry for a document it has seen. A kept npm cache must never
  hold packuments, because make-fetch-happen 15.0.6 `lib/cache/entry.js:403-407` answers from a stale stored copy
  when the registry cannot be reached, and packuments carry `max-age=300` without `must-revalidate`. And a passing
  audit does not show that a document holds what the packument advertises (next paragraph), so "the kept copy is
  verified in every run" was a wrong claim.

**npm accepts an attestation document with no attestations in it.** pacote 21.5.1 `lib/registry.js:239-345` reads
the document's `attestations` list, asks for registry keys only if a bundle names a key id, verifies each bundle
that is there, and then sets `_attestations` from the packument. It never compares the list with what the packument
advertises. `{"attestations":[]}` therefore verifies nothing and raises no error, and npm 11.20.0
`lib/utils/verify-signatures.js:361-362` counts the package under "verified attestations". The same holds for a
document with one bundle left out. This is so with or without any cache; a store would add that such a document,
once in it, stays, and that whoever can write the Actions cache could switch the attestation check off for a
package without any red check. (Found in review of #2027 with an offline reproduction; the lines above were read in
npm 11.20.0's `node_modules`.) Measured 2026-11-30: each of the 241 live documents for `main`'s lockfile holds
exactly two bundles, npm's publish attestation v0.1 and a SLSA provenance (v1 in 240, v0.2 in one).

**Not measured.** The `audit` job restores npm's shared cache (`actions/setup-node` with `cache: npm`). Whether
that cache ever holds attestation documents or packuments depends on which job saved it. If it does, the two
weaknesses above apply to today's job as well.

**If the audit is red with that parse failure.** It is the registry, not the pull request. Check the address with
`curl -sD - https://registry.npmjs.org/-/npm/v1/attestations/<name>@<version>`: `content-type: text/plain` and the
body `OK` confirm it. Re-running on the same runner within minutes does not help; a new commit lands on another
runner. Only npm can clear the object, so reporting it is Alex's call. If a store is ever proposed again, it needs
its own check that a kept document holds the bundles the packument advertises, a test that runs the real audit
against an empty and a shortened document, and Alex's typed line, because it loosens the check.
