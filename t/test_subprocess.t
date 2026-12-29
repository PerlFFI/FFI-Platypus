use Test2::V0 -no_srand => 1;
use File::Spec;
use FFI::Temp;
use lib 't/lib';
use Test::Subprocess;

# Tests for the test helper t/lib/Test/Subprocess.pm (gh#462)

# the results of the checks that are made in $code, without making them
# part of this test.
sub checks
{
  my($code) = @_;
  my $events = intercept { $code->() };
  my @facets = map { $_->facet_data } @$events;
  my @ok   = map { $_->{assert}->{pass} ? 1 : 0 } grep { $_->{assert} } @facets;
  my @diag = map { $_->{details} } grep { $_->{tag} eq 'DIAG' } map { @{ $_->{info} || [] } } @facets;
  (\@ok, join("\n", @diag));
}

sub check_not_launched
{
  my($child) = @_;

  ok !$child->launched, 'not launched';
  like $child->outcome, qr/^could not be launched: .*\$!=.+ \(\d+\) \$\^E=.* \(\d+\) \$\?=-?\d+$/, 'outcome';

  my($ok, $diag) = checks(sub {
    $child->launch_ok;
    $child->status_is(0);
    $child->status_is($child->status);
    $child->status_isnt(0);
  });
  is $ok, [0,0,0,0], 'all checks fail, including for a nonzero status';
  like $diag, qr/subprocess could not be launched/, 'diagnostic has the outcome';
  like $diag, qr/\n  \[an argument\]\n/, 'diagnostic has the arguments';
  my $count = () = $diag =~ /subprocess could not be launched/g;
  is $count, 1, 'reported once';
}

subtest 'failed launch' => sub {
  my $dir = FFI::Temp->newdir;
  my $child = run_subprocess(File::Spec->catfile("$dir", 'bogus'), 'an argument');
  is $child->status, ($^O eq 'MSWin32' ? 255 << 8 : -1), 'status';
  like $child->err, qr/Can't (?:spawn|exec) /, 'the warning is kept in stderr';
  like $child->outcome, qr/^could not be launched: Can't spawn /, 'outcome has the warning' if $^O eq 'MSWin32';
  # $! and $^E are not tested, since a real launch may not preserve them
  note $child->outcome;
  check_not_launched($child);
};

subtest 'shell is not used' => sub {
  my $child = run_subprocess('exit 3');
  ok !$child->launched, 'not launched';
};

subtest 'failed launch as reported on Windows' => sub {
  my $mock = mock 'Test::Subprocess' => (
    override => [
      _system => sub {
        $! = 2;
        warn qq{Can't spawn "$_[0]": $!};
        $! = 0;
        $? = 255 << 8;
      },
    ],
  );

  my $child = run_subprocess('bogus', 'an argument');
  is $child->status, 255 << 8, 'status';
  like $child->outcome, qr/\$!=.+ \(2\) /, 'errno is from when the launch failed';
  like $child->outcome, qr/^could not be launched: Can't spawn "bogus": /, 'outcome has the warning';
  like $child->err, qr/Can't spawn/, 'the warning is kept in stderr';
  check_not_launched($child);
};

# Perl on Windows also warns that it can't spawn a process that did run,
# if it has a negative exit status.  This is what abort does, so it is
# what the closure thread test gets.
subtest 'negative exit status' => sub {
  my $check = sub {
    my($child) = @_;
    ok $child->launched, 'launched';
    is $child->status, 255 << 8, 'status';
    my($ok) = checks(sub {
      $child->launch_ok;
      $child->status_isnt(0);
      $child->status_is(0);
    });
    is $ok, [1,1,0], 'only the exit status is wrong';
    note $child->outcome;
  };

  subtest 'real' => sub {
    my $child = run_perl_code('use POSIX (); print STDERR "did run\n"; POSIX::_exit(-1)');
    like $child->err, qr/^did run\n/, 'did run';
    $check->($child);
  };

  subtest 'mock' => sub {
    my $mock = mock 'Test::Subprocess' => (
      override => [
        _system => sub {
          warn qq{Can't spawn "$_[0]": $!};
          $? = 255 << 8;
        },
      ],
    );
    local $! = 2;
    my $child = run_subprocess('bogus');
    $check->($child);
    like $child->outcome, qr/^exited with a negative status/, 'outcome';
  };
};

subtest 'unexpected exit' => sub {
  # 255 is also what Windows has for a failed launch
  foreach my $exit (3, 255)
  {
    my $child = run_perl_code(<<'PERL', $exit);
      print "some output\n";
      print STDERR "some error\n";
      exit $ARGV[0];
PERL
    ok $child->launched, 'launched';
    is $child->status, $exit << 8, 'status';
    is $child->out, "some output\n", 'stdout';
    is $child->err, "some error\n", 'stderr';

    my($ok, $diag) = checks(sub {
      $child->launch_ok;
      $child->status_isnt(0);
      $child->status_is(0);
    });
    is $ok, [1,1,0], 'only the exit status is wrong';
    like $diag, qr/subprocess exited with $exit /, 'diagnostic has the exit status';
    like $diag, qr/\nstdout:\nsome output\nstderr:\nsome error\n/, 'diagnostic has the output';
  }
};

subtest 'killed by a signal' => sub {
  skip_all 'no signals on Windows' if $^O eq 'MSWin32';
  my $child = run_perl_code('kill 9, $$; sleep 10;');
  ok $child->launched, 'launched';
  like $child->outcome, qr/^killed by signal 9/, 'outcome';
  my($ok) = checks(sub { $child->status_is(0) });
  is $ok, [0], 'not a success';
};

subtest 'unexpected output' => sub {
  my $child = run_perl_code('print "some output\n"');

  my($ok, $diag) = checks(sub {
    $child->launch_ok;
    $child->status_is(0);
    $child->diag_if_failing;
  });
  is $ok, [1,1], 'checks pass';
  is $diag, '', 'no diagnostic if passing';

  ($ok, $diag) = checks(sub {
    $child->status_is(0);
    is $child->out, 'other output';
    $child->diag_if_failing;
  });
  is $ok, [1,0], 'only the output is wrong';
  like $diag, qr/subprocess exited with 0 .*\nstdout:\nsome output\n/s, 'diagnostic if failing';
};

done_testing;
