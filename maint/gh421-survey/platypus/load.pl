# usage: perl -MSurveyRecorder load.pl Module::A Module::B ...
use strict; use warnings;
$| = 1;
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
print STDERR "STUBBED\t@SurveyRecorder::STUBBED\n";
