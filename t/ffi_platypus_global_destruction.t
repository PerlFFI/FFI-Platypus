use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::CheckLib;
use lib 't/lib';
use Test::Subprocess;

# A native destructor attached as DESTROY, with an object(Class) argument,
# is called for the objects that are still alive when the program exits,
# in global destruction.  Perl destroys the remaining objects in no
# particular order then, so the type of that argument (and its class
# name) may already have been destroyed (gh#441).

my $lib = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

subtest 'attached DESTROY with an object argument' => sub {

  my $child = run_perl_code(<<'PERL', $lib);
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

  $child->launch_ok or return;
  my($out, $err) = ($child->out, $child->err);
  $child->status_is(0);
  is $err, '', 'no errors or warnings in global destruction';
  is [ sort grep { /^freed/ } split /\n/, $out ], [ map { "freed $_" } 0..6 ], 'each native destructor ran once';
  like $out, qr/^id 0\nfreed 0\n/, 'destroyed before the exit';
  is [ grep { $_ eq 'ok' } split /\n/, $out ], [ 'ok' ], 'program ran to the end';
  $child->diag_if_failing;
};

# The same with a custom type, whose Perl handlers may also have been
# destroyed by then (gh#453).  The handlers can be plain or blessed code
# references; references to objects are undefined early in global
# destruction.
foreach my $blessed (0, 1)
{
  subtest "attached DESTROY with a custom type argument (blessed handlers: $blessed)" => sub {

    my $child = run_perl_code(<<'PERL', $lib, $blessed);
      use strict;
      use warnings;
      use FFI::Platypus;

      my($lib, $blessed) = @ARGV;
      sub handler { my($code) = @_; $blessed ? bless($code, 'GdHandler') : $code }

      {
        package GdObj;
        my $ffi = FFI::Platypus->new( api => 2, lib => [ $lib ] );
        $ffi->mangler(sub { "gd_object_$_[0]" });
        $ffi->custom_type( gd_t => {
          native_type         => 'opaque',
          perl_to_native      => main::handler(sub { ${$_[0]} }),
          perl_to_native_post => main::handler(sub { print "post $main::phase\n" }),
          native_to_perl      => main::handler(sub { defined $_[0] ? bless \(my $ptr = $_[0]), 'GdObj' : undef }),
        });
        $ffi->attach( [ new => '_new' ] => [ 'int' ] => 'gd_t' );
        $ffi->attach( id => [ 'gd_t' ] => 'int' );
        $ffi->attach( [ free => 'DESTROY' ] => [ 'gd_t' ] => 'void' );
      }

      {
        # makes and frees an object, using all three handlers, from its
        # DESTROY
        package GdLate;
        sub new { my($class, $id) = @_; bless { id => $id }, $class }
        sub DESTROY
        {
          my($self) = @_;
          local $main::phase = 'late';
          my $obj = GdObj::_new($self->{id});
          print "late @{[ $obj->id ]}\n";
        }
      }

      # report errors from DESTROY in global destruction, which perl only
      # does with global warnings on (not with -w, which would also warn
      # about things that are not being tested here)
      $^W = 1;
      $| = 1;
      # where the post handler is called from
      our $phase = 'before';

      # one that is destroyed before the program exits
      {
        my $obj = GdObj::_new(0);
        print "id @{[ $obj->id ]}\n";
      }

      # and some that are still alive in global destruction
      our @keep = map { GdObj::_new($_) } 1..5;
      my $lexical = GdObj::_new(6);
      our @late = map { GdLate->new($_) } 101..103;
      print "ok\n";
      $phase = 'after';
PERL

    $child->launch_ok or return;
    my($out, $err) = ($child->out, $child->err);
    $child->status_is(0);
    is $err, '', 'no errors or warnings in global destruction';
    is [ sort grep { /^freed/ } split /\n/, $out ], [ sort map { "freed $_" } 0..6, 101..103 ], 'each native destructor ran once';
    is [ sort grep { /^late/ } split /\n/, $out ], [ map { "late $_" } 101..103 ], 'objects made and used in global destruction';

    # the post handler runs after each call that takes a gd_t: id and
    # free for object 0 before the exit, free for objects 1..6 after it,
    # and id and free for each object that GdLate makes
    my %post;
    $post{$_}++ for grep { /^post/ } split /\n/, $out;
    is \%post, { 'post before' => 2, 'post after' => 6, 'post late' => 6 }, 'post handler calls';

    my @lines = grep { !/^post/ } split /\n/, $out;
    is [ @lines[0,1] ], [ 'id 0', 'freed 0' ], 'destroyed before the exit';
    is [ grep { $_ eq 'ok' } split /\n/, $out ], [ 'ok' ], 'program ran to the end';
    $child->diag_if_failing;
  };
}

done_testing;
