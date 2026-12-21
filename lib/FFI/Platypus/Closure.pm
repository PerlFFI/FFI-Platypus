package FFI::Platypus::Closure;

use strict;
use warnings;
use 5.008004;
use FFI::Platypus;
use Scalar::Util qw( refaddr);
use Carp qw( croak );
use overload '&{}' => sub {
  my $self = shift;
  sub { $self->{code}->(@_) };
}, bool => sub { 1 }, fallback => 1;

# ABSTRACT: Platypus closure object
# VERSION

=head1 SYNOPSIS

create closure with OO interface

 use FFI::Platypus::Closure;
 my $closure = FFI::Platypus::Closure->new(sub { print "hello world\n" });

create closure from Platypus object

 use FFI::Platypus 2.00;
 my $ffi = FFI::Platypus->new( api => 2 );
 my $closure = $ffi->closure(sub { print "hello world\n" });

use closure

 $ffi->function(foo => ['()->void'] => 'void')->call($closure);

=head1 DESCRIPTION

This class represents a Perl code reference that can be called from compiled code.
When you create a closure object, you can pass it into any function that expects
a function pointer.  Care needs to be taken with closures because compiled languages
typically have a different way of handling lifetimes of objects.  You have to make
sure that if the compiled code is going to call a closure that the closure object
is still in scope somewhere, or has been made sticky, otherwise you may get a
segment violation or other mysterious crash.

[version 2.17]

The native function pointer for a closure must be called from the same thread
where that function pointer was created.  This happens the first time the
closure is passed to a C function, not when the closure object is constructed
with L</new>.  With L<threads> a closure object cloned into a child thread gets
its own function pointer, belonging to the child thread, the first time it is
passed to C from that thread.  If a library calls your callback from a thread
that it created itself, see the FAQ entry
L<FFI::Platypus/Can I call a closure from a thread created by a C library?>.

=head1 CONSTRUCTOR

=head2 new

 my $closure = FFI::Platypus::Closure->new($coderef);

Create a new closure object; C<$coderef> must be a subroutine code reference.

=cut

sub new
{
  my($class, $coderef) = @_;
  croak "not a coderef" unless ref($coderef) eq 'CODE';
  my $self = bless { code => $coderef, cbdata => {}, sticky => 0 }, $class;
  $self;
}

sub add_data
{
  my($self, $payload, $type) = @_;
  $self->{cbdata}{$type} = bless \$payload, 'FFI::Platypus::ClosureData';
}

sub get_data
{
  my($self, $type) = @_;

  # under ithreads the data from the parent thread is not cloned (see
  # CLONE_SKIP below), so it will be undef in a child thread.
  if (exists $self->{cbdata}->{$type} && defined ${$self->{cbdata}->{$type}}) {
      return ${$self->{cbdata}->{$type}};
  }

  return 0;
}

=head1 METHODS

=head2 call

 $closure->call(@arguments);
 $closure->(@arguments);

Call the closure from Perl space.  May also be invoked by treating
the closure object as a code reference.

=cut

sub call
{
  my $self = shift;
  $self->{code}->(@_)
}

=head2 sticky

 $closure->sticky;

Mark the closure sticky, meaning that it won't be free'd even if
all the reference of the object fall out of scope.

[version 2.12]

Returns C<$self>, so this method may be chained.

=cut

sub sticky
{
  my($self) = @_;
  unless( $self->{sticky}) {
    $self->{sticky} = 1;
    $self->_sticky;
  }
  return $self;
}

=head2 unstick

 $closure->unstick;

Unmark the closure as sticky.

[version 2.12]

Returns C<$self>, so this method may be chained.

=cut

sub unstick
{
  my($self) = @_;
  if( $self->{sticky} ) {
    $self->{sticky} = 0;
    $self->_unstick;
  }
  return $self;
}

package FFI::Platypus::ClosureData;

# VERSION

# The C closure belongs to the thread that created it, so don't let a
# child thread use it, or free it when the child thread exits.
sub CLONE_SKIP { 1 }

1;
