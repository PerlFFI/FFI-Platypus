package
    Test::Subprocess;

use strict;
use warnings;
use Test2::API qw( context );
use Capture::Tiny qw( capture );
use Exporter qw( import );
use File::Spec;

# Run a subprocess in a test, keeping apart: a process that could not be
# launched, a process that failed, and a process with unexpected output
# (gh#462).
#
#  my $child = run_perl_code($code, @args);
#  $child->launch_ok or return;
#  $child->status_is(0);
#  is $child->out, "ok\n", 'output';
#  $child->diag_if_failing;

our @EXPORT = qw( run_subprocess run_perl_code );

# Never uses the shell, which would hide a failed launch: without the
# block Windows tries again with the shell if the command does not exist.
# Separate so that it can be mocked.
sub _system { system { $_[0] } @_ }

# Run a command, returns an object with the results.
sub run_subprocess
{
  my(@command) = @_;

  my %error;
  my $save_error = sub {
    %error = (
      errno    => $!+0,
      error    => "$!",
      os_errno => $^E+0,
      os_error => "$^E",
    ) unless %error;
  };

  my $launch_warning;
  my $crashed;

  my($out, $err, $status) = capture {
    # If the process could not be launched $? is -1, except on Windows,
    # where there is a warning and $? is 255 << 8.  Perl on Windows does
    # exactly the same for a process that was launched, but has a negative
    # exit status, as with abort or an unhandled exception.  Only a real
    # failure sets $!, so it is cleared first to tell them apart.
    local $SIG{__WARN__} = sub {
      my($message) = @_;
      if($message =~ /^Can't (?:spawn|exec) /)
      {
        if($! == 0)
        {
          $crashed = 1;
        }
        else
        {
          $save_error->();
          $launch_warning = $message;
        }
      }
      print STDERR $message;
    };
    $! = 0;
    _system(@command);
    my $status = $?;
    $save_error->() if $status == -1;
    $status;
  };

  bless {
    command  => \@command,
    out      => $out,
    err      => $err,
    status   => $status,
    warning  => $launch_warning,
    crashed  => $crashed,
    launched => ($status != -1 && !defined $launch_warning) ? 1 : 0,
    %error,
  }, __PACKAGE__;
}

# Run Perl code with the same perl and @INC as the test.  It is written to
# a file, since a multi-line -e does not survive the command line quoting
# on Windows.
sub run_perl_code
{
  my($code, @args) = @_;
  require FFI::Temp;
  my $dir = FFI::Temp->newdir;
  my $script = File::Spec->catfile($dir, 'child.pl');
  open my $fh, '>', $script or die "unable to write $script: $!";
  print $fh $code;
  close $fh or die "unable to write $script: $!";
  # perl's own warnings about the locale of the environment (as on some
  # CI hosts) are not what the tests are looking for
  local $ENV{PERL_BADLANG} = 0;
  run_subprocess($^X, (map { "-I$_" } grep { !ref } @INC), $script, @args);
}

sub out      { $_[0]->{out}      }
sub err      { $_[0]->{err}      }
sub status   { $_[0]->{status}   }
sub launched { $_[0]->{launched} }

# Human readable description of how the process ended.
sub outcome
{
  my($self) = @_;
  my $status = $self->status;
  unless($self->launched)
  {
    # Perl's own warning is the best evidence, if there is one: $! and $^E
    # may have changed by the time that the warning handler is called.
    # (elsewhere than on Windows the warning is usually from the forked
    # process, and so is only in stderr)
    my $warning = defined $self->{warning} ? $self->{warning} : '';
    $warning =~ s/\s+\z//;
    $warning .= ' ' if $warning ne '';
    return sprintf 'could not be launched: %s$!=%s (%d) $^E=%s (%d) $?=%d', $warning, @{$self}{qw( error errno os_error os_errno status )};
  }
  return sprintf q{exited with a negative status, as with abort or an exception (perl warns that it can't spawn it, but it did run) ($?=%d)}, $status
    if $self->{crashed};
  return sprintf 'killed by signal %d%s ($?=%d)', $status & 127, ($status & 128 ? ', core dumped' : ''), $status
    if $status & 127;
  sprintf 'exited with %d ($?=%d)', $status >> 8, $status;
}

sub report
{
  my($self) = @_;
  my $report = "subprocess @{[ $self->outcome ]}\n";
  $report .= "command:\n";
  $report .= defined $_ ? "  [$_]\n" : "  undef\n" for @{ $self->{command} };
  foreach my $name (qw( out err ))
  {
    my $text = $self->{$name};
    $text = '' unless defined $text;
    $report .= "std$name:" . ($text eq '' ? " (empty)\n" : "\n$text");
    $report .= "\n" unless $report =~ /\n\z/;
  }
  $report;
}

sub _ok
{
  my($self, $ok, $name) = @_;
  my $ctx = context(level => 1);
  $ctx->ok($ok, $name);
  $self->_diag($ctx) unless $ok;
  $ctx->release;
  $ok;
}

# only once, however many of the checks fail
sub _diag
{
  my($self, $ctx) = @_;
  $ctx->diag($self->report) unless $self->{reported}++;
}

# Test that the process was launched, whatever it did after that.
sub launch_ok
{
  my($self, $name) = @_;
  $self->_ok($self->launched, defined $name ? $name : 'subprocess was launched');
}

# Test $?.  These fail if the process was not launched.
sub status_is
{
  my($self, $expected, $name) = @_;
  $self->_ok($self->launched && $self->status == $expected ? 1 : 0, defined $name ? $name : "exit status is $expected");
}

sub status_isnt
{
  my($self, $unexpected, $name) = @_;
  $self->_ok($self->launched && $self->status != $unexpected ? 1 : 0, defined $name ? $name : "exit status is not $unexpected");
}

# Call after checking the output: reports the process as a diagnostic if
# anything in the current (sub)test has failed, and as a note if not.
sub diag_if_failing
{
  my($self) = @_;
  my $ctx = context();
  if($ctx->hub->is_passing)
  {
    $ctx->note($self->report);
  }
  else
  {
    $self->_diag($ctx);
  }
  $ctx->release;
}

1;
