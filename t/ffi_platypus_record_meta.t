use Test2::V0 -no_srand => 1;
use FFI::Platypus;
use FFI::Platypus::Record::Meta;
use Data::Dumper qw( Dumper );
use lib 't/lib';
use Test::Subprocess;

my $ffi = FFI::Platypus->new;
$ffi->lib(undef);

subtest 'basic' => sub {

  my $meta = FFI::Platypus::Record::Meta->new(
    [ 'uint8', 'uint8', 'pointer', 'float', 'double' ],
  );
  isa_ok $meta, 'FFI::Platypus::Record::Meta';
  like $meta->ffi_type, qr/^-?[0-9]+$/, "meta->ffi_type = @{[ $meta->ffi_type ]}";
  is $meta->size, 0, 'meta->size';
  is $meta->alignment, 0, 'meta->alignment';

  my $got = $meta->element_pointers;
  my $exp = [map { FFI::Platypus::Record::Meta::_find_symbol($_) } qw( uint8 uint8 pointer float double )];

  is
    $got,
    $exp,
    'meta->element_pointers'
  or diag Dumper([[map { sprintf "0x%x", $_ } @$got],[ map { sprintf "0x%x", $_ } @$exp]]);
};

subtest 'bogus types' => sub {

  {
    local $@ = '';
    eval { FFI::Platypus::Record::Meta->new(qw( completely bogsu )) };
    like "$@", qr/passed something other than a array ref/;
  }

  {
    local $@ = '';
    eval { FFI::Platypus::Record::Meta->new([qw( completely bogsu )]) };
    like "$@", qr/unknown type: completely/;
  }

};

subtest 'global destruction' => sub {

  # Metadata that is still alive when the program exits is freed in
  # global destruction, which may destroy the types of the functions
  # that free it first (gh#441).
  my $child = run_perl_code(<<'PERL');
    use strict;
    use warnings;
    use FFI::Platypus;
    {
      package GdRec;
      use FFI::Platypus::Record;
      record_layout_1(qw( sint32 value string name ));
    }
    our @keep = map { GdRec->new( value => $_ ) } 1..3;
    our @meta = map { FFI::Platypus::Record::Meta->new([ 'sint32', 'double' ]) } 1..3;
    print "ok\n";
PERL

  $child->launch_ok or return;
  $child->status_is(0);
  is $child->out, "ok\n", 'output';
  is $child->err, '', 'no errors in global destruction';
  $child->diag_if_failing;
};

done_testing;
