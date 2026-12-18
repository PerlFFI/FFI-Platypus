use strict; use warnings;
BEGIN { unless(eval q{ use threads; 1 }) { print "1..0 # SKIP no threads\n"; exit } }
use Thread::Queue;
# TEMPORARY control, no FFI::Platypus: does creating a thread from a thread
# whose creator has exited work on this platform?
print "1..1\n";
my $to_b = Thread::Queue->new; my $from_b = Thread::Queue->new;
my $a = threads->create(sub {
  my $b = threads->create(sub {
    $from_b->enqueue(threads->tid);
    $to_b->dequeue;
    my @r = map { threads->create(sub { 'x' })->join } 1..5;
    $from_b->enqueue(join '', @r);
  });
  1;
});
my $tid = $from_b->dequeue;
$a->join;
my $b = threads->object($tid);
$to_b->enqueue('go');
my $r = $from_b->dequeue;
$b->join;
print $r eq 'xxxxx' ? "ok 1\n" : "not ok 1\n";
