package FFI::Platypus::Record::Meta;

use strict;
use warnings;
use 5.008004;

# ABSTRACT: FFI support for structured records data
# VERSION

=head1 DESCRIPTION

This class is private to FFI::Platypus.  See L<FFI::Platypus::Record> for
the public interface to Platypus records.

=cut

# thread ownership of the metadata, by address; only used with ithreads
my %owner;

{
  require FFI::Platypus;
  my $ffi = FFI::Platypus->new(
    api          => 2,
  );
  $ffi->bundle;
  $ffi->mangler(sub {
    my($name) = @_;
    $name =~ s/^/ffi_platypus_record_meta__/;
    $name;
  });

  $ffi->type('opaque' => 'ffi_type');

  # Not a custom type: an attached function with a custom type cannot be
  # called from a thread other than the one that attached it, and these
  # are attached once, by whichever interpreter loads this module first,
  # and used by every thread that defines or frees a record (gh#441).
  $ffi->type('object(FFI::Platypus::Record::Meta)' => 'meta_t');

  $ffi->attach( _find_symbol => ['string'] => 'ffi_type');

  $ffi->attach( new => ['ffi_type[]','int'] => 'opaque', sub {
    my($xsub, $class, $elements, $closure_safe) = @_;

    if(ref($elements) ne 'ARRAY')
    {
      require Carp;
      Carp::croak("passed something other than a array ref to @{[ __PACKAGE__ ]}");
    }

    my @element_type_pointers;
    foreach my $element_type (@$elements)
    {
      my $ptr = _find_symbol($element_type);
      if($ptr)
      {
        push @element_type_pointers, $ptr;
      }
      else
      {
        require Carp;
        Carp::croak("unknown type: $element_type");
      }
    }

    push @element_type_pointers, undef;

    my $ptr = $xsub->(\@element_type_pointers, $closure_safe);
    $owner{$ptr} = FFI::Platypus::_interpreter() if FFI::Platypus::_ITHREADS;
    bless \$ptr, $class;
  });

  $ffi->attach( ffi_type         => ['meta_t'] => 'ffi_type'   );
  $ffi->attach( size             => ['meta_t'] => 'size_t'     );
  $ffi->attach( alignment        => ['meta_t'] => 'ushort'     );
  $ffi->attach( element_pointers => ['meta_t'] => 'ffi_type[]' );

  if(FFI::Platypus::_ITHREADS)
  {
    # A thread is given a copy of the object, but the metadata belongs to the
    # interpreter that made it: only that one frees it, and not while a thread
    # descended from it may still use a function that has the record by value.
    # (Not a wrapper around the attached function: when an interpreter is
    # destroyed perl takes the references to objects apart, which can leave
    # a wrapper without the function that it wraps.)
    $ffi->attach( [ DESTROY => '_free' ] => ['meta_t'] => 'void' );
    no strict 'refs';
    *{__PACKAGE__ . '::DESTROY'} = sub {
      my($self) = @_;
      return unless ($owner{$$self}||0) == FFI::Platypus::_interpreter();
      return if FFI::Platypus::_dying_with_others();
      delete $owner{$$self};
      $self->_free;
    };
  }
  else
  {
    $ffi->attach( DESTROY          => ['meta_t'] => 'void'       );
  }
}

sub ptr { ${ shift() } }

1;
