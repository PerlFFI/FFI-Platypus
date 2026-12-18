use strict; use warnings; use JSON::PP; use CPAN::Meta;
my %req; my %self;
for my $d (glob "src/*/*") {
  next unless -d $d;
  my ($mf) = grep { -f } map {"$d/$_"} qw(META.json META.yml);
  next unless $mf;
  my $m = eval { CPAN::Meta->load_file($mf) } or do { warn "meta fail $mf\n"; next };
  $self{$_}=1 for keys %{ $m->provides || {} };
  (my $n = $m->name) =~ s/-/::/g; $self{$n}=1;
  for my $ph (qw(runtime configure build)) {
    my $r = $m->effective_prereqs->requirements_for($ph,'requires')->as_string_hash;
    $req{$_}=1 for keys %$r;
  }
}
delete $req{$_} for grep { $self{$_} || $_ eq 'perl' } keys %req;
require Module::CoreList;
print "$_\n" for sort grep { !Module::CoreList::is_core($_) } keys %req;
