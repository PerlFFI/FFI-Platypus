# gh#421 Phase 1: specialized XSUB survey (exploratory, not for merge)

Survey and prototype for <https://github.com/PerlFFI/FFI-Platypus/issues/421>.
Linux x86_64, perl 5.42.3, FFI::Platypus 2.15_01 (755a8af), Affix v1.4.4 (e6d70ec, infix b5bfd84).
Reverse-dependency lists were fetched from MetaCPAN on 2026-12-18 (`data/list-*.txt`).

## Prototype (this branch, outside this directory)

* `maint/gen-fast-xsub.pl` generates `include/ffi_platypus_fast.h`: monomorphic XSUBs that
  cast `self->address` to a typed C function pointer, plus `ffi_pl_fast_select()`, which
  `_attach` and `_sub_ref` use. Sets: `zmq` (5 signatures, the committed header),
  `grid N` (every arg combo up to arity N over sint32/uint32/sint64/uint64/float/double/opaque/string,
  with those types or void as the return), `list 'ret(a,b)' ...`, `none`.
* Only qualifies: default ABI, not variadic, `!has_argument_out`, plain scalar/opaque/string types.
* `FFI_PLATYPUS_NO_FAST=1` disables selection, so A/B runs use the same build.
* Argument conversion copies the general path (`SvOK` checks, missing args are undef, NULL
  opaque/string returns give undef for api >= 2 and an empty list below that, `current_argv` save/restore).

## Platypus survey (`platypus/`)

* `static.pl` statically extracts `attach`/`function` calls with literal type lists and resolves
  aliases and custom/object types through a real Platypus type parser. No consumer code is run.
  Output: `data/static.tsv`.
* `table-B-scripts/` plus `data/table-B.tsv`: bindings built from tables and loops in 30 dists,
  recovered by reading the source (text parsers and hand transcription).
* `aggregate.pl` merges these into `data/bindings-platypus.tsv` and `data/aggregate.txt`.
* `SurveyRecorder.pm` is a recorder that hooks `FFI::Platypus::function`/`attach`. It has a
  stubbed-library mode, which was written but **not** run across all of CPAN, and a
  `SURVEY_REAL=1` mode that counts calls per binding against the real libraries
  (`data/counts.tsv`). Counting wraps the xsubs, so it was never enabled in timed runs.
* `bench.sh` plus `../workloads/`: interleaved A/B timings (`data/bench*.tsv`), pinned with `taskset -c 4,5`.
* `workloads/parity.pl`: compares the fast and general paths' results and warnings.

## Affix survey (`affix/`)

`AffixSurvey.pm` records `affix`/`wrap` calls and re-wraps each signature with the real
`Affix::wrap`, so eligibility is Affix's own choice (compared by XSUB address). Data is in
`data/affix-bindings.tsv` and `data/affix-out/`.

Paths: the scripts read `GH421_SURVEY`, `GH421_PROTO` and `GH421_AFFIX`, or default to `$PWD`.
Local paths in the data files are replaced with `<placeholders>`.
