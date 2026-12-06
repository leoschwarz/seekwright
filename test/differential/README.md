# Differential harness and parity matrix (F0.1)

Three artefacts live here, and they answer three different questions.

- `matrix/` — *what is the parity story, row by row?* One row per behaviour and per
  surface item, naming the port consumer, the baseline
  evidence this tree keeps, and the kind of verification that backs the claim. It
  is the inventory the finalisation plan asks for, and
  `test_differential_matrix.ml` keeps it honest.
- `corpus/` + `golden/` — *does this behaviour still hold, case by case?* A pinned
  answer in, the port's rendering out, diffed by a plain `dune runtest`.
- `divergences.tsv` — *why is each accepted difference accepted?* One row per
  registered divergence, and the reason in the row is the record; nothing else
  keeps it.

Nothing here reaches the network, a provider endpoint, an API key, or a Python
interpreter. The answers in `golden/` are pinned baseline data: they were taken from
the Python implementation's answers once, the tooling that took them is deleted, and
nothing on this branch re-derives them. That is why the gate can be green without ever
claiming a vendor answers this way — see `ocaml-docs/testing.md`. The accepted
divergences are the record in `divergences.tsv`, read by
`test_differential_matrix.ml`.

## Layout

| Path | Role |
| --- | --- |
| `canon.ml` | The canonical rendering the corpus and goldens are written in: escaping, float formatting, sorted JSON, byte-as-hex. Shared by the projections and the golden runner, and the form the retired oracle projection mirrored. |
| `projection.ml` | One projection per area: reads a corpus input, calls the port, renders answer lines. |
| `test_differential_golden.ml` | The golden runner. One test per golden, plus coverage and floor checks per area. |
| `test_differential_properties.ml` | The property runner: deterministic QCheck properties over the same port surfaces the corpus pins. |
| `test_differential_matrix.ml` | The matrix validator. One test per table, cross-checks against `Config.known_providers` and the corpus areas, and one check holding `divergences.tsv` to the `explicit-divergence` goldens. |
| `divergences.tsv` | The registered divergences: `area`, `case`, `reason`. The reason is the record, and each one repeats in the golden's `reason` header. |
| `corpus/<area>/` | The inputs, as the retired generator wrote them. |
| `golden/<area>/` | The pinned answers. |
| `matrix/*.tsv` | The parity tables: hand-committed, one row per thing, each naming the port consumer, the baseline evidence this tree keeps, and the verification. |

## The golden format (v1)

One file per case: `golden/<area>/<case>.golden`. A header of `key: value` lines,
then the oracle's answer, then — only for a pinned divergence — the port's:

```
area: fetch
case: 08-url-port-range
verification: explicit-divergence
oracle: python
projection: fetch
reason: both trees refuse the URL; the sentence is each parser's own wording
--- oracle
url-refused= invalid port: Port out of range 0-65535
--- port
url-refused= invalid port: 99999 is not a port in 1-65535
```

- `area`, `case`, `verification`, `oracle`, `projection` are required; `reason`
  only accompanies an explicit divergence — and for one, the matrix suite
  requires it to be the text `divergences.tsv` records. `oracle` is `python` —
  the only oracle this harness has. `projection` must equal `area`, and the
  runner refuses an area no projection in `Projection.areas` owns; the mirror
  that once paired each of those with a Python projection per area is retired,
  so the port's own registry is the check.
- `verification` is `differential-golden` (the two trees agree and the golden
  pins that answer) or `explicit-divergence` (they do not, the reason is on the
  record, and the golden pins both answers). The runner refuses any other value,
  so a golden cannot quietly invent a third kind of evidence.
- Determinism: the format carries no secrets, no timestamps, no absolute paths.
  Where a case involves a clock, the projection renders what the port computed
  (a day number, an elapsed comparison), never a wall-clock reading.
  `Canon.reset_key_environment` clears `SEEKWRIGHT_*` key variables at startup, so
  a golden cannot depend on the shell that runs the suite.
- Corpus input by area: `config` inputs are TOML, `sanitize` inputs are raw bytes,
  `text` inputs are a JSON spec whose `hex` field carries the raw bytes — so a
  malformed sequence reaches both projections as bytes instead of being
  re-encoded by the test driver — and every other area is a JSON spec. The
  runner derives the input path from `area`/`case`, so a golden without its
  input is a failure, not an orphan.
- Identity is normalized, not pinned: the `config` projection renders the
  default `fetch.user_agent` as `<default>` and escapes any other value, so a
  release-version bump never moves a golden. `test_metadata` and `test_config`
  pin the exact default string.

## What the runner requires

For every golden: the input exists, the port's projection equals the pinned
answer, and the header is self-consistent. For every `explicit-divergence`
golden: a `reason`, a `--- port` section, the port still answering exactly that
section, **and** the port still disagreeing with the oracle — a divergence that
closes on its own fails the suite the same way a regression does, because the
golden and its row in `divergences.tsv` (or, for a systematic family, the rule
that classifies it) both have to change.

For every area: at least `min_cases` goldens (the floor list in
`test_differential_golden.ml`), and every corpus input has a golden. Those two
checks are what the plan's mutation requirement means in practice — emptying a
corpus or dropping an area thins the gate loudly instead of quietly.

## Property runs (F3.3)

The corpus is an enumeration: a person chose each case, and a golden pins the
answer. Properties are the other half of the same claim. A case list can only
say what someone thought of; a property says what must hold for every input the
generator can make, and the generator is what makes a malformed byte, a lone CR
or a past-the-end offset show up without anyone predicting it.

`test_differential_properties.ml` runs 14 properties, 200 cases each, in five
groups:

| Group | Properties |
| --- | --- |
| `sanitize` | escaping twice changes nothing; removing the inserted zero-width spaces gives the input back (modulo a U+200B the caller wrote) |
| `utf8` | the codepoint slices concatenate to the input and `count` agrees with the array; decoding then encoding valid text is the identity; `take` keeps a prefix and counts what it kept; `strip` reaches a fixed point on any bytes |
| `fetch window` | the window is a prefix of the extraction and the marker appears exactly when `more` is set; an offset past the end is empty text with a truthful flag; an uncapped window is the extraction itself |
| `jsondoc` | every path a rendering prints parses; every path the shape view prints parses; a member's path reads back as that member; an element's path reads back as that element |
| `tabledoc` | a cell's path selects exactly that cell's line |

The `text` area is the enumerated half of the same surface: `count`, `take`,
`strip`/`lstrip`/`rstrip`, `words`, `lines`, `slices`, `repr` and `roundtrip`
over valid Unicode, C0 controls, NBSP/ZWSP, combining marks, emoji, lone
continuations, truncated and overlong sequences, a surrogate encoding and a
five-byte lead. Its inputs are hex, so malformed UTF-8 reaches both projections
as bytes rather than as a string some driver already replaced.

The `provider` area is an adapter's whole answer to one query: the projection
hands the adapter a scripted peer (one reply, or a `pages` table keyed by the
`pageno` the adapter chose to send — which is how SearXNG's paging walk is cast
without a clock), then renders every request it dialled and the verdict it
returned. Two renderings make the request comparable across the two trees, which
percent-encode differently: the query is rendered decoded and sorted, the
destination without it, and the body through the canonical JSON rendering. The
credential is never echoed — its value becomes `sentinel`, so the area pins its
*location* (header or parameter) and nothing else; a bearer header renders as
`Bearer sentinel` rather than echoing the key behind a scheme prefix. A transport case's failure
message deliberately carries the probe key, because the claim under test is that
none of it reaches the caller. A query value never holds a literal `+`: the two
URL writers disagree about whether that byte means a space, and the area is not
about the renderer.

A content adapter's answer is not a snippet, so the result rendering carries the
other two halves — `result text=` and `result text_truncated=` — and the answer
block carries `answer=`. Serper, Scrappa and SearXNG answer those as `-`; without
them Tavily's page text and Linkup's sourced answer would be the parts of the
pair no golden compared. And because Linkup's `fromDate` is the one date an
adapter *computes*, a recency case names the instant its clock reads as `now`
and both projections freeze their clock to it, so the golden pins the arithmetic
rather than the day it was generated.

**Determinism is explicit, not environmental.** Each property gets its own
`Random.State` built from the literal seed `20261113` and a per-property salt,
and every test passes `~count:200` and `~long:false`. `QCHECK_SEED`,
`QCHECK_COUNT` and `QCHECK_LONG` are therefore bypassed: the shell a developer
happens to have cannot change what the gate ran. `QCHECK_SEED=1 QCHECK_COUNT=2`
still runs the same 14 tests over 200 cases each.

**Dependency decision.** `qcheck-core` and `qcheck-alcotest` (`:with-test`, not
a runtime dependency) were chosen over a hand-rolled loop because the only work
left for a framework here is generation and shrinking, and writing those is how
a suite grows a second, worse one. Measured cost in the `default` switch: two
packages, about 5 MB installed, BSD-2-Clause, no transitive dependency this
tree does not already carry (`dune`, `alcotest`, `base-unix`). The decision is
recorded in `dune-project` beside the dependency and in
`test/conformance/README.md`.

## Mutation checks

Each of these is a demonstration that the harness fails on its own bookkeeping,
not only on the port. Run them from the repository root; each one restores
afterwards.

| Mutation | Result |
| --- | --- |
| delete `corpus/fetch/15-window-head.json`, leaving its golden | that case fails: *the golden has no corpus input* |
| add a golden whose input is not in `corpus/` | the same check fails on that golden |
| add `corpus/tabledoc/99-unpinned.json` with no golden | `coverage:tabledoc` fails: *an input nobody pinned is a case the gate does not run* |
| remove an area's `golden/<area>/` directory | `coverage:<area>` fails: *an area is added to the floor, the stanza deps, and the tree together* |
| change a `--- port` sentence in an explicit divergence | the case fails: *the port no longer answers as its divergence was pinned* |
| rewrite a golden's oracle section to match a pinned divergence | the case fails: *this divergence has closed, so the golden must become differential-golden* |
| change a reason in `divergences.tsv` | the matrix suite fails: *the record and the golden disagree about the reason* |
| delete a row from `divergences.tsv`, leaving its golden | the matrix suite fails: *these explicit-divergence goldens name no row and share their reason with no other golden* |
| register a row for a `case` with no golden | the matrix suite fails: *a row about a golden the tree does not carry outlived its evidence* |
| delete a `matrix/*.tsv` | the table's test fails: *the matrix has no …* |
| put `unknown consumer` in any matrix cell | the table fails: *the matrix names a consumer or a verification, never a shrug* |
| point a matrix row at a module that does not exist | the table fails: *points at …, which is not in the sandbox the test runs in* |
| rename a matrix column | the table fails: *the header changed* |
| let a not-ported row claim a real verification kind | the table fails: *it must say which wave will verify it (pending-F\*)* |
| drop a behaviour row from `behaviours.tsv` | the cross-check fails: *the behaviour rows and the corpus disagree about coverage — areas with a corpus but no row: router* |
| raise an area's `min_cases` above its golden count | `coverage:<area>` fails: *pins N goldens, below the floor of N+1* |
| invert the `utf8` slice-partition assertion in the property suite | `utf8: the codepoint slices are the input, in order` fails with a shrunk counterexample |

## Regeneration is closed

The corpus and the goldens are a committed baseline; nothing on this branch
re-derives them. The generator that did — a corpus writer, a Python projection
per area, and a golden generator over both — read the Python implementation's
`docs/reference/` pages, imported that implementation's modules, and ran under
the dependency set it pinned. This branch carries none of that and the files are
gone. Re-deriving the baseline would need a checkout of the implementation the
baseline was taken from, and what it produced would be a new baseline rather
than a correction — see `ocaml-docs/testing.md`, "The differential harness".

The gate is the whole of it:

```bash
dune runtest test/differential --force        # the port's projection against every pin
```

There is no port-side driver either. A program that prints the projection of the code
under test is only ever a way to re-pin a golden from the thing that golden constrains,
and the sole guard on it was nobody running it — so it is deleted, and the goldens are
labelled for what they always were in this checkout: snapshot pins of this tree's
behaviour, taken once from the Python implementation's answers. Moving one is a
deliberate edit in the change that moves it.

The generator ran the Python projection and the port's over the same directory
and wrote one golden per case, aborting on an unregistered mismatch: accepting a
divergence was a decision made in the open, and it landed in the golden's
`reason` line. Those decisions are now rows in `divergences.tsv`, and the matrix
suite refuses a row without its `explicit-divergence` golden, a golden without a
row (unless a systematic rule covers it), and a reason that does not repeat in
the golden's header. The two systematic shapes carry the rule's reason instead
of a row each: the extractor-default difference (`trafilatura` vs `stdlib`, a P6
decision) and pydantic's structured validation report vs the port's one sentence.
A corpus input the port could not read aborted regeneration rather than pinning
a golden — an invariant of the baseline, which is now why an unreadable input is
a frozen case the port must still answer.

`matrix/*.tsv` is hand-maintained committed data: the validator reads the tables
in the tree, so a column change is an edit to the table and to the pinned header
in `test_differential_matrix.ml`.

### Changing the harness

A **case** cannot be added: the baseline is fixed, and the case lists that made
one were the deleted generator's reviewable form. Editing a golden to match the
port is the same move in disguise — the pinned answer is the evidence, and a
golden rewritten to agree with the port is a divergence erased rather than
closed.

An **area** would need its baseline from a checkout that carries the Python
tree. If one ever arrives, it costs three coordinated changes and the harness
refuses to run with fewer: a projection in `projection.ml` registered in
`Projection.areas`, a floor entry plus a glob pair in this `dune` file, and a row
in `behaviours.tsv` pointing at `corpus/<area>` — the matrix validator compares
those claims against the directories that actually exist.

## The matrix

Two tables, one row per thing this tree has to keep true:

| Table | Row per |
| --- | --- |
| `behaviours.tsv` | behaviour — the baseline evidence, the port module and suite, status |
| `surface.tsv` | surface item — the three tools, the REST routes, the operational paths, the CLI, the log and journal fields |

`providers.tsv` and `config-fields.tsv` used to sit here. They re-typed the provider
vocabulary (endpoint, auth, default price, timeout, constraint behaviour, result field,
quota class, live status) and the config-key vocabulary that `Factory.Registry.rows`
states and `ocaml-tools/surface.ml` prints from the code; the validator spent a third of
its lines policing the copies. The code is the owner, so both tables and their arms are
deleted, and what this harness keeps is the evidence pointer per behaviour, which nothing
else in the tree records.

`test_differential_matrix.ml` pins the headers and column counts, requires every cell to
be filled, keeps each table's state column inside its own closed vocabulary, and requires
every verification cell to name a kind from the plan's vocabulary —
`unit`, `differential-golden`, `loopback-integration`,
`official-conformance`, `local-live`, `keyless-live`, `keyed-live`,
`explicit-divergence` — or to be an explicit `pending-F*` on a row whose port side
does not exist yet. A ported or honoured row resting on `pending` fails, and a
not-ported row may not claim a verification it does not have. Every `.ml` pointer
a row names has to exist in the sandbox — pointers are port-owned, so the source
globs in this `dune` file carry this tree and nothing outside it — and a row
crediting a consumer that was renamed away or never written is a failure. A
`baseline` cell names the evidence that survives here: `differential:<area>` for a
corpus area, `differential-golden(provider)` where a pinned provider golden set
exists for the name, or the port suite. The areas the behaviour rows claim must be
exactly the areas `corpus/` carries; the provider and config-key vocabularies are not the
matrix's to restate, since `Config.known_providers` and the surface manifest own them.

## Accepted divergences

`divergences.tsv` is the record: one `area`, `case`, `reason` row per accepted
divergence, and each row's reason is repeated in that golden's `reason` header.
`test_differential_matrix.ml` holds the two directions together — a row without
its `explicit-divergence` golden says nothing, and a golden with no row (unless a
systematic rule covers it) or no reason is a decision nobody wrote — so the
reasons are committed data rather than a comment in a generator that no longer
runs. Two shapes are systematic and carry no row of their own: pydantic's
structured validation report against the port's one sentence (the wording rule),
and the port's `stdlib` `fetch.extractor` default against the oracle's
`trafilatura` (the extractor-default rule, a P6 backend decision). Everything
else that answers differently is a row.
