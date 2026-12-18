require LibUI;
my @lazy = qw[uiWindowPosition uiWindowContentSize uiColorButtonColor uiNewArea uiNewScrollingArea uiDateTimePickerTime
  uiDateTimePickerSetTime uiFontButtonFont uiLoadControlFont uiDrawMatrixTransformPoint uiDrawMatrixTransformSize
  uiAttributeColor uiAttributeUnderlineColor uiDrawTextLayoutExtents uiNewTable];
for my $s (@lazy) {
    for my $n ( 0 .. 5 ) {
        my @a = ( 0, {}, 0, 0, 0 )[ 0 .. $n - 1 ];
        last if eval { &{"LibUI::$s"}(@a); 1 } || $@ !~ /Too (many|few) arguments/;
    }
}
print "ok\n";
