package SurveyRecorder;

# Loaded with -MSurveyRecorder before a consumer module.  Records every
# FFI::Platypus binding as it is created, with native types resolved by
# Platypus itself.  Symbol lookup, library discovery, bundles and missing
# Aliens are stubbed so that modules load without their native libraries.
# Every bound address points at a stub returning 0, so a module that calls
# into its library at load time gets 0/NULL rather than crashing.

use strict;
use warnings;
use Scalar::Util qw( refaddr );
use File::Basename qw( dirname );

our $OUT  = $ENV{SURVEY_OUT} || die "SURVEY_OUT";
our $DIST = $ENV{SURVEY_DIST} || 'unknown';
our $MOD  = 'unknown';
our $STUB_LIB = dirname(__FILE__) . '/libsurveystub.so';

my %pending;   # refaddr(function obj) => record
my @records;

# --- stub FFI::CheckLib -------------------------------------------------
BEGIN { unless($ENV{SURVEY_REAL}) {
  $INC{'FFI/CheckLib.pm'} = __FILE__;
  package FFI::CheckLib;
  our $VERSION = '99';
  our @EXPORT = qw( find_lib assert_lib check_lib check_lib_or_exit find_lib_or_exit find_lib_or_die );
  our @EXPORT_OK = qw( which where has_symbols );
  require Exporter; our @ISA = ('Exporter');
  sub find_lib { wantarray ? ($SurveyRecorder::STUB_LIB) : $SurveyRecorder::STUB_LIB }
  sub find_lib_or_die { goto &find_lib }
  sub find_lib_or_exit { goto &find_lib }
  sub assert_lib { 1 }
  sub check_lib { 1 }
  sub check_lib_or_exit { 1 }
  sub which { undef }
  sub where { () }
  sub has_symbols { 1 }
  sub system_path { [] }
}}

# --- stub missing Alien:: modules ----------------------------------------
push @INC, sub {
  my(undef, $file) = @_;
  return if $ENV{SURVEY_REAL};
  return unless $file =~ m{^(Acme/)?Alien/};
  (my $pkg = $file) =~ s{\.pm$}{}; $pkg =~ s{/}{::}g;
  my $src = qq{package $pkg; our \$VERSION='99';
    sub dynamic_libs { ('$STUB_LIB') } sub install_type { 'system' }
    sub cflags { '' } sub libs { '' } sub cflags_static { '' } sub libs_static { '' }
    sub version { '99' } sub bin_dir { () } sub dist_dir { '/nonexistent' }
    sub atleast_version { 1 } sub exact_version { 1 } sub max_version { 1 }
    sub runtime_prop { {} } sub config { undef } sub import {} sub alien_helper { {} }
    sub AUTOLOAD { return } push \@SurveyRecorder::STUBBED, '$pkg'; 1;};
  open my $fh, '<', \$src;
  return $fh;
};
our @STUBBED;

require FFI::Platypus;
require FFI::Platypus::Function;
require FFI::Platypus::DL;
require FFI::Platypus::Bundle;
require FFI::Platypus::Constant;

my $stub_addr = do {
  my $h = FFI::Platypus::DL::dlopen($STUB_LIB, FFI::Platypus::DL::RTLD_PLATYPUS_DEFAULT()) or die "dlopen stub";
  FFI::Platypus::DL::dlsym($h, 'ffi_survey_stub') or die "dlsym stub";
};
my($stub_vstr, $stub_99) = do {
  my $h = FFI::Platypus::DL::dlopen($STUB_LIB, FFI::Platypus::DL::RTLD_PLATYPUS_DEFAULT());
  (FFI::Platypus::DL::dlsym($h, 'ffi_survey_stub_version_string'), FFI::Platypus::DL::dlsym($h, 'ffi_survey_stub_99'));
};
# stand-in for a missing symbol: version queries get a high version so
# version-gated bindings are still created; everything else returns 0
sub _stub_for { my $n = shift // ''; $n =~ /version_string|version_str$/i ? $stub_vstr : $n =~ /version_(major|minor)|_version$|version_number/i ? $stub_99 : $stub_addr }

sub norm
{
  my($t) = @_;
  my $m = $t->meta;
  my $k = $m->{type};
  if(!defined $k) { my $n = $m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type}; return (($m->{type_code} & 0xf000) == 0x4000 ? "object<$n>" : "unknown<$m->{type_code}>") }
  if($k eq 'scalar')        { return $m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type} }
  if($k eq 'string')        { return $m->{access} eq 'rw' ? 'string_rw' : 'string' }
  if($k eq 'pointer')       { return "$m->{ffi_type}*" }
  if($k eq 'array')         { return ($m->{element_type}//'') eq 'opaque' ? 'opaque[]' : "$m->{ffi_type}\[]" }
  if($k eq 'record')        { return $m->{class} ? "record($m->{class})*" : "fixedstring($m->{size})" }
  if($k eq 'record_value')  { return "record_value($m->{class})" }
  if($k eq 'closure')       { return 'closure' }
  if($k eq 'custom_perl')   {
    my $nat = $m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type};
    $nat = 'string' if ($m->{element_type}//'') eq '' && $m->{ffi_type} eq 'pointer' && $t->type_code == 0; # unused
    my $dir = join '', ($m->{custom_perl_to_native} || $m->{custom_perl_to_nat} ? 'i' : ''), ($m->{custom_native_to_perl} || $m->{custom_nat_to_perl} ? 'o' : '');
    return "custom<$nat>";
  }
  return "$k:$m->{ffi_type}";
}

our $REAL = $ENV{SURVEY_REAL} ? 1 : 0;   # real libraries + call counting
our %COUNT;                               # refaddr(inner function) => calls
our %BYADDR;                              # refaddr(inner function) => record

sub _rec_from_args {
  my($self, $name, $wrapper, @a) = @_;
  my $fixed = shift @a;
  my $va = (@a && ref $a[0] eq 'ARRAY') ? shift @a : undef;
  my $ret = defined $a[0] ? $a[0] : 'void';
  $fixed = [] if !$va && @$fixed == 1 && $fixed->[0] eq 'void';
  my @types = map { $self->{tp}->parse($_) } @$fixed, @{ $va || [] };
  return {
    dist => $DIST, module => $MOD,
    c_name => (ref $name ? "@$name" : "$name"),
    wrapper => $wrapper, variadic => ($va ? 1 : 0),
    api => $self->{api}, abi => $self->{abi},
    mode => 'function', perl_name => '', proto => '',
    args => join(',', map { norm($_) } @types),
    nfixed => scalar(@$fixed),
    ret => ($ret eq 'void' ? 'void' : norm($self->{tp}->parse($ret))),
    ret_src => "$ret", args_src => join(',', map { "$_" } @$fixed),
  };
}

sub _counter {
  my($id, $code) = @_;
  my $proto = prototype $code;
  my $w = sub { $COUNT{$id}++; goto &$code };
  Scalar::Util::set_prototype(\&$w, $proto) if defined $proto;
  $w;
}

package FFI::Platypus {
  no warnings 'redefine';

  unless($SurveyRecorder::REAL) {
    my $orig_find_symbol = \&FFI::Platypus::find_symbol;
    *FFI::Platypus::find_symbol = sub { my $a = eval { $orig_find_symbol->(@_) }; defined $a ? $a : SurveyRecorder::_stub_for($_[1]) };
    *FFI::Platypus::lib = sub {
      my($self, @new) = @_;
      push @{ $self->{lib} }, map { ref $_ eq 'CODE' ? (eval { $_->() } // $STUB_LIB) : $_ } @new if @new;
      @{ $self->{lib} || [] };
    };
    my $orig_bundle = \&FFI::Platypus::bundle;
    *FFI::Platypus::bundle = sub {
      my $pkg = ref $_[1] eq 'ARRAY' ? $_[1][0] : (defined $_[1] && !ref $_[1] ? $_[1] : caller);
      goto &$orig_bundle if $pkg =~ /^FFI::(Platypus|C|Build)\b/;
      my $self = shift; push @{$self->{lib}}, $STUB_LIB; $self };
    *FFI::Platypus::find_lib = sub { my $self = shift; $self->lib($STUB_LIB); $self };
  }

  my $orig_new = \&FFI::Platypus::new;
  *FFI::Platypus::new = sub { my($class, %args) = @_; delete $args{experimental}; $orig_new->($class, %args) };

  my $orig_function = \&FFI::Platypus::function;
  *FFI::Platypus::function = sub {
    my $wrapper = ref $_[-1] eq 'CODE' ? 1 : 0;
    my $f = $orig_function->(@_);
    return $f unless defined $f;
    my($self, $name, @a) = @_;
    pop @a if $wrapper;
    my $rec = eval { SurveyRecorder::_rec_from_args($self, $name, $wrapper, @a) }
      || { dist => $DIST, module => $MOD, c_name => "$name", ret => '?', args => '?', mode => 'function' };
    $rec->{called_from} = join ':', (caller(0))[1,2];
    my $inner = $f->isa('FFI::Platypus::Function::Wrapper') ? $f->[0] : $f;
    $BYADDR{Scalar::Util::refaddr $inner} = $rec; $rec->{_obj} = $inner;
    push @records, $rec;
    $f;
  };

  my $orig_attach = \&FFI::Platypus::attach;
  *FFI::Platypus::attach = sub {
    my $before = @records;
    my $r = $orig_attach->(@_);
    if(@records > $before) {
      my $rec = $records[-1];
      $rec->{mode} = 'attach';
      my @a = @_[1..$#_]; pop @a if ref $a[-1] eq 'CODE';
      my $n = shift @a; shift @a; shift @a if ref $a[0] eq 'ARRAY'; shift @a;
      $rec->{perl_name} = ref $n ? $n->[1] : $n;
      $rec->{proto} = defined $a[0] ? $a[0] : '';
    }
    $r;
  };
}

package FFI::Platypus::Function::Function {
  no warnings 'redefine';
  my $orig_attach = \&FFI::Platypus::Function::Function::_attach;
  *FFI::Platypus::Function::Function::_attach = sub {
    my($self, $perl_name, $path, $proto) = @_;
    my $id = Scalar::Util::refaddr $self;
    my $rec = $BYADDR{$id};
    if($rec && $rec->{mode} eq 'function') { $rec->{mode} = 'function_attach'; $rec->{perl_name} = $perl_name; $rec->{proto} = $proto // '' }
    my $r = &$orig_attach;
    if($SurveyRecorder::REAL) {
      no strict 'refs'; no warnings 'redefine';
      my $code = \&{$perl_name};
      *{$perl_name} = SurveyRecorder::_counter($id, $code);
    }
    $r;
  };
  my $orig_sub_ref = \&FFI::Platypus::Function::Function::_sub_ref;
  *FFI::Platypus::Function::Function::_sub_ref = sub {
    my $id = Scalar::Util::refaddr $_[0];
    my $rec = $BYADDR{$id};
    $rec->{sub_ref} = 1 if $rec;
    my $code = &$orig_sub_ref;
    $SurveyRecorder::REAL ? SurveyRecorder::_counter($id, $code) : $code;
  };
  my $orig_call = \&FFI::Platypus::Function::Function::call;
  *FFI::Platypus::Function::Function::call = sub {
    my $id = Scalar::Util::refaddr $_[0];
    $COUNT{$id}++;
    if(my $rec = $BYADDR{$id}) { $rec->{used_call} = 1 }
    goto &$orig_call;
  };
}

package SurveyRecorder;

sub flush
{
  open my $fh, '>>', $OUT or die "open $OUT: $!";
  my @cols = qw( dist module mode perl_name c_name ret args nfixed variadic wrapper proto api abi sub_ref used_call ret_src args_src called_from );
  for my $r (@records) {
    next if $r->{_flushed}++;
    print $fh join("\t", map { my $v = $r->{$_} // ''; $v =~ s/[\t\n]/ /g; $v } @cols), "\n";
  }
}

sub flush_counts {
  return unless $REAL && $ENV{SURVEY_COUNTS};
  open my $fh, '>>', $ENV{SURVEY_COUNTS} or die;
  for my $id (keys %COUNT) {
    my $r = $BYADDR{$id} || {};
    print $fh join("\t", $ENV{SURVEY_WORKLOAD} // '', $r->{dist}//'', $r->{c_name}//'?', $r->{perl_name}//'', $r->{mode}//'', $r->{ret}//'?', $r->{args}//'?', $r->{variadic}//'', $r->{wrapper}//'', $r->{api}//'', $COUNT{$id}), "\n";
  }
  %COUNT = ();
}

END { flush(); flush_counts() }

1;
