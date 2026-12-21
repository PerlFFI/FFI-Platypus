# FFI::Platypus contributor and agent instructions

## Minimum Perl version

FFI::Platypus supports Perl 5.8.4 (`MIN_PERL_VERSION` in `Makefile.PL`).
Do not raise the minimum version required by the distribution without the
maintainer's explicit approval. This applies to all Perl code that is
shipped or run by the test suite: `lib/`, `t/`, `inc/`, `examples/`,
`Makefile.PL`, `.fbx` files and code embedded in tests.

The minimum version is detected automatically when the distribution is
built, so a single newer construct anywhere, including a test, raises it
and breaks the old-Perl CI jobs (with `Perl 5.010 or better required`).
In particular, do not use without approval:

- `//` and `//=` (5.10): use `defined($x) ? $x : $default`
- `say`, `state`, `given`/`when` or `use feature` (5.10)
- `use v5.10` or higher, or `use 5.010` or higher
- the `/r` regex modifier, `package NAME { ... }` blocks,
  `package NAME VERSION` (5.12/5.14)
- `...` (yada yada), `each`/`keys`/`values` on array references, and
  other 5.12+ features
- core modules or module features that are newer than the minimum Perl
  (for example `Thread::Queue`'s `dequeue_timed`), unless they are
  declared as a prerequisite

XS and C code must likewise only use perl API that is available in 5.8.4
or provided by `include/ppport.h`.

If a change genuinely needs a newer Perl, stop and ask rather than raising
the requirement.

## Optional local CI reproduction with cip

If `cip` is installed locally, agents may use it to reproduce Linux CI
failures or to test against older versions of Perl that are not otherwise
installed locally. Look for `cip` on the `PATH` or check for a local
checkout in `~/dev/cip`.

Use the relevant Linux CI configuration and Perl version when reproducing
a failure, and report the configuration and test results in the PR.
Using `cip` is optional; it is not a prerequisite for developing or
contributing to Platypus.

## Required pre-PR Perl::Critic check

Before opening a pull request or pushing a revision to an existing pull
request that changes Perl code (including test files under `t/`), run
the repository's Perl::Critic author test from the repository root:

```sh
prove -v xt/author/critic.t
```

This test checks both `lib/` and `t/` using the checked-in
`perlcriticrc` profile. A successful `make test` is not a substitute:
the CI static job also runs author tests.

If the author-test dependencies are missing, install them into the
development Perl environment (for example, with `cpanm`):

```sh
cpanm Test2::Suite Test2::Tools::PerlCritic Perl::Critic Perl::Critic::Community
```

Then rerun the author test. A skipped test because a dependency is missing
does not count as a pass. Fix violations and rerun the check before
submitting. Do not weaken the profile or suppress violations merely to
make CI pass. If the check genuinely cannot be run in the available
environment, explicitly report the blocker in the PR or revision summary;
do not claim it passed.

Where the Dist::Zilla author environment is available, also run the
complete static checks used in CI:

```sh
dzil run --no-build -- prove -lr xt
```

Report the actual commands and results in the PR's testing summary,
alongside relevant runtime tests.

### Recurring pitfall: overloaded objects

The `Community::OverloadOptions` policy requires explicit boolean
overload behavior as well as a fallback option. For example, a test
object that implements numeric conversion and should always be true can
use:

```perl
use overload
  '0+'     => sub { ${$_[0]} },
  'bool'   => sub { 1 },
  fallback => 1;
```

Choose boolean semantics appropriate to the object rather than relying on
an implicit numeric or string conversion.

## Commits

Prefer small, focused commits that each do one thing over commits that
do several things at once. For example, keep a fix, an unrelated
cleanup and a documentation change in separate commits, so that each
can be reviewed (and if needed reverted) on its own.

When addressing review comments on a pull request, apply the fixes in at
least one commit per review point, and say in the reply to each point
which commit addresses it. Points may share a commit only when they are
so tightly coupled that separating them would be awkward, such as two
comments asking for changes to the same lines; say so in the replies.

## Changes file

Entries in `Changes` do not need to be exhaustive. Keep each one short,
1 to 5 lines at most, and focused on what a user of Platypus needs to
know: what changed in behavior, what was fixed, and anything they may
need to do about it. Leave the details (how it was fixed, internals,
tests) to the documentation, and to the pull request and issue,
referring to them in `(gh#xxx)` notation, for example `(gh#453)`.

## Version notes in the documentation

Mark documentation of new features with the version that introduces
them, in the `[version x.xx]` notation already used in the POD:

- A new method, function, option or module gets `[version x.xx]` as a
  paragraph of its own directly after its heading (or `=item`), before
  its usage and description. See `ignore_not_found` and `api` in
  `lib/FFI/Platypus.pm`.
- A paragraph that describes a new feature or behavior of an existing
  method gets `[version x.xx]` as a paragraph of its own directly
  before it. See the code reference wrapper of `function` in
  `lib/FFI/Platypus.pm`.

Use the version of the first stable (non-development) release that
will include the change, usually the one after the `version` in
`dist.ini`. If it is not clear which version that will be, ask.
