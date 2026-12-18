#!/usr/bin/env perl
# Static extraction of FFI::Platypus bindings from source text, no code is run.
# usage: static.pl <distname> <srcdir>  -> TSV on stdout
# Finds ->attach( / ->function( / Declare-style attach/function calls with a
# literal type list, and ->type( native => alias ) declarations for resolution.
use strict; use warnings;
use File::Find;
use Text::Balanced qw( extract_bracketed );
use FFI::Platypus;

my($dist, $dir) = @ARGV;
my @files;
find(sub { push @files, $File::Find::name if /\.p[ml]$/ && $File::Find::name !~ m{/(t|xt|inc|maint|author|examples?|bench|share|fbx|ffi|corpus)/} }, $dir);

my(@aliases, %custom, @calls);
for my $f (@files) {
  open my $fh, '<', $f or next; local $/; my $src = <$fh>;
  $src =~ s/^=\w+.*?^=cut\b//msg;            # drop POD
  $src =~ s/(?<![\$\\'"])#[^\n]*//g;          # crude comment strip
  while($src =~ /(?:->\s*|\b)(attach|function|type|custom_type|load_custom_type)\s*(?=\()/g) {
    my($kind, $pos) = ($1, pos $src);
    my($body) = extract_bracketed(substr($src, $pos), '()[]{}"\'');
    next unless defined $body;
    $body = substr($body, 1, -1);
    my @parts = split_top($body);
    if($kind eq 'type') {
      push @aliases, [ unq($parts[0]), unq($parts[1]) ] if @parts == 2 && lit($parts[0]) && lit($parts[1]);
    } elsif($kind eq 'custom_type') {
      my $n = unq($parts[0]); next unless defined $n;
      my($nat) = $body =~ /native_type\s*=>\s*['"]([^'"]+)/;
      $custom{$n} = $nat // 'opaque';
    } elsif($kind eq 'load_custom_type') {
      my $n = unq($parts[1]); $custom{$n} = 'opaque?' if defined $n;
    } else {
      push @calls, [ $f, $kind, @parts ];
    }
  }
}

my $ffi = FFI::Platypus->new( api => 1 );
$ffi->type('opaque' => 'pointer');
for my $c (keys %custom) {
  my $nat = $custom{$c} =~ /^(opaque\?|.*\$.*)$/ ? 'opaque' : $custom{$c};
  eval { $ffi->custom_type($c => { native_type => $nat, perl_to_native => sub {} }) };
}
for (1..5) { for my $a (@aliases) { eval { $ffi->type($a->[0] => $a->[1]) unless $ffi->{tp}->have_type($a->[1]) } } }

sub nt {
  my($t) = @_;
  return '?dyn' unless defined $t;
  return 'void' if $t eq 'void';
  my $o = eval { $ffi->{tp}->parse($t) };
  return "?$t" unless $o;
  my $m = $o->meta;
  my $k = $m->{type};
  if(!defined $k) { my $n = $m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type}; return (($m->{type_code} & 0xf000) == 0x4000 ? "object<$n>" : "unknown<$m->{type_code}>") }
  return $m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type} if $k eq 'scalar';
  return $m->{access} eq 'rw' ? 'string_rw' : 'string' if $k eq 'string';
  return "$m->{ffi_type}*" if $k eq 'pointer';
  return (($m->{element_type}//'') eq 'opaque' ? 'opaque' : $m->{ffi_type}).'[]' if $k eq 'array';
  return 'closure' if $k eq 'closure';
  return 'custom<'.($m->{ffi_type} eq 'pointer' ? 'opaque' : $m->{ffi_type}).'>' if $k eq 'custom_perl';
  return "record*" if $k eq 'record';
  return "record_value" if $k eq 'record_value';
  return "$k:$m->{ffi_type}";
}

for my $c (@calls) {
  my($f, $kind, @p) = @$c;
  pop @p if @p && $p[-1] =~ /^\s*(sub\b|\\&|\$\w+\s*$)/ && @p > 3;  # wrapper
  my $name = $p[0] // '';
  my $nm = $name =~ /^\s*\[\s*(['"]?)([\w:]+)\1/ ? $2 : (lit($name) ? unq($name) : '?dyn');
  my $args = $p[1];
  my($status, @a) = ('ok');
  if(defined $args && $args =~ /^\s*\[\s*qw\s*[\(\[\{\/<](.*?)[\)\]\}\/>]\s*\]\s*$/s) {
    @a = split ' ', $1;
  } elsif(defined $args && $args =~ /^\s*\[(.*)\]\s*$/s) {
    my @ap = split_top($1);
    for (@ap) { if(lit($_)) { push @a, unq($_) } elsif(/^\s*$/) {} else { $status = 'dynargs'; push @a, undef } }
  } else { $status = 'dynargs' }
  my $var = 0; my $ri = 2;
  if(defined $p[2] && $p[2] =~ /^\s*\[/) { $var = 1; $ri = 3; }
  my $ret = defined $p[$ri] ? (lit($p[$ri]) ? unq($p[$ri]) : undef) : 'void';
  $status = 'dynret' if !defined $ret && $status eq 'ok';
  @a = () if @a == 1 && defined $a[0] && $a[0] eq 'void';
  (my $rel = $f) =~ s{^\Q$dir\E/?}{};
  print join("\t", $dist, $rel, $kind, $nm, nt($ret), join(',', map { nt($_) } @a), $var, $status), "\n";
}

sub lit { defined $_[0] && $_[0] =~ /^\s*(?:'[^']*'|"[^"\$\@]*"|[A-Za-z_]\w*(?=\s*$)|q\{[^}]*\}|qw?\([^)]*\))\s*$/s }
sub unq { my $s = shift; return undef unless defined $s; $s =~ s/^\s+|\s+$//g; $s =~ s/^(?:'|")(.*)(?:'|")$/$1/s; $s =~ s/^q\{(.*)\}$/$1/s; $s }

sub split_top {
  my($s) = @_; my @out; my $depth = 0; my $cur = ''; my $q;
  my @ch = split //, $s;
  for(my $i = 0; $i < @ch; $i++) {
    my $c = $ch[$i];
    if($q) { $cur .= $c; $q = undef if $c eq $q && $ch[$i-1] ne '\\'; next }
    if($c eq '"' || $c eq "'") { $q = $c; $cur .= $c; next }
    if($c =~ /[\(\[\{]/) { $depth++ } elsif($c =~ /[\)\]\}]/) { $depth-- }
    if($depth == 0 && ($c eq ',' || ($c eq '=' && ($ch[$i+1]//'') eq '>'))) {
      $i++ if $c eq '=';
      push @out, $cur if $cur =~ /\S/; $cur = ''; next;
    }
    $cur .= $c;
  }
  push @out, $cur if $cur =~ /\S/;
  # bareword before => is a string
  @out;
}
