# REQ/REP lockstep over inproc in one process is impossible (blocking), so
# use DEALER/ROUTER with multipart messages: N request/reply round trips.
use strict; use warnings; use Time::HiRes (); my $T0;
use ZMQ::FFI qw( ZMQ_DEALER ZMQ_ROUTER );
my $n = shift // 100_000;
my $ctx = ZMQ::FFI->new( soname => 'libzmq.so.5' );
my $router = $ctx->socket(ZMQ_ROUTER); $router->bind("inproc://rr");
my $dealer = $ctx->socket(ZMQ_DEALER); $dealer->connect("inproc://rr");
my $sum = 0; $T0 = Time::HiRes::time();
for my $i (1 .. $n) {
  $dealer->send("req$i");
  my($id, $body) = $router->recv_multipart;
  $router->send_multipart([$id, "rep:$body"]);
  $sum += length $dealer->recv;
}
printf "zmq_reqrep n=%d sum=%s secs=%.4f\n", $n, $sum, Time::HiRes::time() - $T0;
