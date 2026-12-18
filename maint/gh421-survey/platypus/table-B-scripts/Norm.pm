package Norm;
use strict; use warnings;
our %MAP = (
  'char'=>'sint8','signed char'=>'sint8','unsigned char'=>'uint8','uchar'=>'uint8','bool'=>'uint8',
  'short'=>'sint16','unsigned short'=>'uint16','ushort'=>'uint16',
  'int'=>'sint32','signed int'=>'sint32','unsigned int'=>'uint32','unsigned'=>'uint32','uint'=>'uint32',
  'long'=>'sint64','unsigned long'=>'uint64','ulong'=>'uint64','long long'=>'sint64','unsigned long long'=>'uint64',
  'int8'=>'sint8','int16'=>'sint16','int32'=>'sint32','int64'=>'sint64',
  'int8_t'=>'sint8','int16_t'=>'sint16','int32_t'=>'sint32','int64_t'=>'sint64',
  'uint8_t'=>'uint8','uint16_t'=>'uint16','uint32_t'=>'uint32','uint64_t'=>'uint64',
  'size_t'=>'uint64','ssize_t'=>'sint64','off_t'=>'sint64','dev_t'=>'uint64','time_t'=>'sint64','pid_t'=>'sint32',
  'uid_t'=>'uint32','gid_t'=>'uint32','mode_t'=>'uint32','intptr_t'=>'sint64','uintptr_t'=>'uint64',
  'pointer'=>'opaque','void*'=>'opaque','long double'=>'longdouble','enum'=>'uint32','senum'=>'sint32',
);
sub n {
  my ($t,$alias) = @_; $alias ||= {};
  return '' unless defined $t;
  $t =~ s/^\s+|\s+$//g; $t =~ s/\s+/ /g;
  my $seen=0;
  while (exists $alias->{$t} && $seen++ < 20) { $t = $alias->{$t}; }
  my $suffix = '';
  if ($t =~ s/\s*\*$//) { $suffix='*'; }
  elsif ($t =~ s/\s*(\[\d*\])$//) { $suffix=$1; $suffix =~ s/\d+//; }
  $t = n($t,$alias) if exists $alias->{$t};
  $t = $MAP{$t} if exists $MAP{$t};
  return "$t$suffix";
}
sub row { print join("\t", map { defined $_ ? $_ : '' } @_), "\n"; }
1;
