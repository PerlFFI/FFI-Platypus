use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use Capture::Tiny qw( capture );
use File::Spec;
use FFI::CheckLib;
use FFI::Temp;

# A native destructor attached as DESTROY, with an object(Class) argument,
# is called for the objects that are still alive when the program exits,
# in global destruction.  Perl destroys the remaining objects in no
# particular order then, so the type of that argument (and its class
# name) may already have been destroyed (gh#441).

my $lib = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

sub run_script
{
  my($code, @args) = @_;
  # written to a file, since a multi-line -e does not survive the command
  # line quoting on Windows
  my $tmp = FFI::Temp->newdir;
  my $script = File::Spec->catfile($tmp, 'gd.pl');
  open my $fh, '>', $script or die "unable to write $script: $!";
  print $fh $code;
  close $fh;
  # perl's own warnings about the locale of the environment (as on some
  # CI hosts) are not what this is looking for
  local $ENV{PERL_BADLANG} = 0;
  my($out, $err, $exit) = capture {
    system $^X, (map { "-I$_" } grep { !ref } @INC), $script, @args;
  };
  note "stdout: $out";
  note "stderr: $err";
  ($out, $err, $exit);
}

subtest 'attached DESTROY with an object argument' => sub {

  my($out, $err, $exit) = run_script(<<'PERL', $lib);
    use strict;
    use warnings;
    use FFI::Platypus;

    {
      package GdObj;
      my $ffi = FFI::Platypus->new( api => 2, lib => [ $ARGV[0] ] );
      $ffi->mangler(sub { "gd_object_$_[0]" });
      $ffi->attach( new => [ 'int' ] => 'object(GdObj)' => sub {
        my($xsub, $class, $id) = @_;
        $xsub->($id);
      });
      $ffi->attach( id      => [ 'object(GdObj)' ] => 'int'  );
      $ffi->attach( [ free => 'DESTROY' ] => [ 'object(GdObj)' ] => 'void' );
    }

    $| = 1;

    # one that is destroyed before the program exits
    {
      my $obj = GdObj->new(0);
      print "id @{[ $obj->id ]}\n";
    }

    # and some that are still alive in global destruction
    our @keep = map { GdObj->new($_) } 1..5;
    my $lexical = GdObj->new(6);
    print "ok\n";
PERL

  is $exit, 0, 'exit status';
  is $err, '', 'no errors or warnings in global destruction';
  is [ sort grep { /^freed/ } split /\n/, $out ], [ map { "freed $_" } 0..6 ], 'each native destructor ran once';
  like $out, qr/^id 0\nfreed 0\n/, 'destroyed before the exit';
  is [ grep { $_ eq 'ok' } split /\n/, $out ], [ 'ok' ], 'program ran to the end';
};

done_testing;
