use lib '.'; use Norm;
my ($f)=@ARGV; open my $fh,'<',$f; my @l=<$fh>; my $s=join '',@l;
my %alias=('RtMidiPtr'=>'record','RtMidiInPtr'=>'record','RtMidiOutPtr'=>'record','RtMidiCCallback'=>'closure');
my ($b4) = $s =~ /my %binds_4 = \((.*?)\n    \);/s; my ($b5) = $s =~ /my %binds_5 = \((.*?)\n    \);/s;
for my $set ([$b4,''],[$b5,'5']) { my ($t,$v)=@$set;
while ($t =~ /(\w+)\s*=>\s*\[\s*\[([^\]]*)\]\s*=>\s*'([^']+)'\s*(,\s*\\&\w+)?\s*\]/g) {
  my ($n,$a,$r,$w)=($1,$2,$3,$4);
  my @a = grep {$_ ne 'void'} ($a =~ /'([^']+)'/g);
  my $st = $n eq 'rtmidi_get_port_name' ? ($v ? 'partial:rtmidi>=5 variant (replaces v4 signature)' : 'partial:rtmidi v4 variant (replaced in >=5)') : 'ok';
  Norm::row('MIDI-RtMidi-FFI','lib/MIDI/RtMidi/FFI.pm','attach',$n,Norm::n($r,\%alias),join(',',map{Norm::n($_,\%alias)}@a),0,$st,$w?1:0);
}}
Norm::row('MIDI-RtMidi-FFI','lib/MIDI/RtMidi/FFI.pm','function','rtmidi_get_version','string','',0,'ok',0);
Norm::row('MIDI-RtMidi-FFI','lib/MIDI/RtMidi/FFI.pm','function','rtmidi_api_name','string','sint32',0,'ok',0);
