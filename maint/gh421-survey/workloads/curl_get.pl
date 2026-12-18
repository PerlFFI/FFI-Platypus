# Fetch a small document N times with one reused easy handle, into a
# Perl scalar via the writefunction callback path (Net::Swirl::CurlEasy).
use strict; use warnings; use Time::HiRes (); my $T0;
use Net::Swirl::CurlEasy;
my($url, $n) = @ARGV; $n //= 2000;
my $curl = Net::Swirl::CurlEasy->new;
my $sum = 0; $T0 = Time::HiRes::time();
for (1 .. $n) {
  my $body = '';
  $curl->setopt( url => $url )
       ->setopt( writefunction => sub { my(undef, $data) = @_; $body .= $data } )
       ->perform;
  my $code = $curl->getinfo('response_code');
  $sum += length($body) + ($code // 0);
}
printf "curl_get n=%d sum=%s secs=%.4f\n", $n, $sum, Time::HiRes::time() - $T0;
