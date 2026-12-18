# FFI::Platypus contributor and agent instructions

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
