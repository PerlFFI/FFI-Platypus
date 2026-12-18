# usage: perl -MSurveyRecorder load.pl Module::A Module::B ...
use strict; use warnings;
$| = 1;
if(my $pre = $ENV{SURVEY_PRE}) { do $pre; die "preload $pre: $@" if $@ }
for my $m (@ARGV) {
  local $SurveyRecorder::MOD = $m;
  local $SIG{ALRM} = sub { die "timeout\n" };
  alarm 30;
  my $ok = eval "package main; require $m; 1";
  alarm 0;
  my $e = $@; $e =~ s/\n.*//s if defined $e;
  print STDERR $ok ? "OK\t$m\n" : "FAIL\t$m\t$e\n";
  SurveyRecorder::flush();
}
for my $sub (split /,/, $ENV{SURVEY_CALL} // '') {
  local $SurveyRecorder::MOD = "call:$sub";
  no strict 'refs';
  my $ok = eval { &{$sub}(); 1 };
  my $e = $@; $e =~ s/\n.*//s;
  print STDERR $ok ? "OK\tcall:$sub\n" : "FAIL\tcall:$sub\t$e\n";
  SurveyRecorder::flush();
}
print STDERR "STUBBED\t@SurveyRecorder::STUBBED\n";
