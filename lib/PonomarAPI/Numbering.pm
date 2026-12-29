package PonomarAPI::Numbering;

# The lectionary cites Scripture by the chapters and verses of the Slavonic Bible. The Greek
# text and Brenton's translation number some passages differently, so that, for example,
# Jeremiah 31:31 is there Jeremiah 38:31, and 31:31 is about Moab.
#
# version => book => Slavonic chapter => [ [ Slavonic verses => verses in that version ], ... ]
#   '20-26' => '19-25'     the same chapter, one verse less
#   '1'     => '4:14'      another chapter
#   '10-24' => '10-24/2'   the second set of verses with these numbers in the chapter
#   '10b'   => '9'         a part of a verse, looked up before the whole verse
#   '7'     => ''          not in that version
# The two sides are matched one to one, except that a single verse may become several.
# Verses not listed have the same numbers. The table was made by comparing the texts for every
# Old Testament reading in the lectionary; it is not a full concordance of the two numberings.

use strict;
use warnings;

my @PROVERBS_31 = (
	[ '1-9' => '26:1-9' ], [ '10-24' => '10-24/2' ], [ 25 => '26/2' ], [ 26 => '25/2' ],
	[ '27-28' => '27-28/2' ], [ 29 => '28/2' ], [ '30-32' => '29-31/2' ],
);
my @PROVERBS_13 = ([ '18-26' => '17-25' ]);

our %TABLE = (
	'el/bible/spt' => {
		Gen => { 43 => [ [ '23-34' => '22-33' ] ] },
		Ex  => { 40 => [
			[ '7-8' => '' ], [ 9 => 7 ], [ '10a' => 8 ], [ '10b' => 9 ], [ 10 => '8-9' ], [ 11 => '' ], [ '12-27' => '10-25' ],
			[ 28 => '' ], [ 29 => 26 ], [ '30-32' => '' ], [ '33-38' => '27-32' ],
		] },
		III_Kings => { 7 => [ [ 51 => 37 ] ] },
		Prov  => { 13 => \@PROVERBS_13, 31 => \@PROVERBS_31 },
		Isa   => { 9 => [ [ 15 => 14 ], [ '16-21' => '15-20' ] ] },
		Jerem => { 31 => [ [ '1-40' => '38:1-40' ] ] },
		Mica  => { 5 => [ [ 1 => '4:14' ], [ '2-15' => '1-14' ] ] },
		Mal   => { 4 => [ [ 4 => 6 ], [ '5-6' => '4-5' ] ] },
	},
	'en/bible/brenton' => {
		Prov  => { 13 => \@PROVERBS_13, 31 => \@PROVERBS_31 },
		Jerem => { 31 => [ [ '1-34' => '38:1-34' ], [ 35 => '38:37' ], [ '36-37' => '38:35-36' ], [ '38-40' => '38:38-40' ] ] },
		# the Song of the Three Youths has numbers of its own, between verses 23 and 24
		Dan => { 3 => [
			[ 24 => '' ], [ '25-51' => '1-27/2' ], [ 52 => '28-29/2' ], [ '53-57' => '30-34/2' ], [ 58 => '36/2' ], [ 59 => '35/2' ],
			[ '60-90' => '37-67/2' ], [ '91-100' => '24-33/3' ],
		] },
	},
);

my %compiled;

# { verse => [ [chapter, verse, set], ... ] } and the last verse of the chapter, or nothing
sub _chapter {
	my ($version, $book, $chapter) = @_;
	my $rules = ($TABLE{$version}{$book} || return)->{$chapter} or return;
	return @{ $compiled{"$version $book $chapter"} ||= do {
		my (%to, $last);
		$last = 0;
		for (@$rules) {
			my ($from, $to) = @$_;
			my ($a, $b, $part) = $from =~ /^(\d+)(?:-(\d+))?([ab]?)$/ or die "bad rule $from";
			$b //= $a;
			$last = $b if $b > $last;
			my @to;
			if (length $to) {
				my ($c, $x, $y, $set) = $to =~ m{^(?:(\d+):)?(\d+)(?:-(\d+))?(?:/(\d))?$} or die "bad rule $to";
				@to = map { [ $c // $chapter, $_, $set // 1 ] } $x .. ($y // $x);
				die "uneven rule $from => $to" if $a != $b && @to != $b - $a + 1;
			}
			$to{ $_ . $part } = !@to ? [] : $a == $b ? \@to : [ $to[ $_ - $a ] ] for $a .. $b;
		}
		[ \%to, $last ];
	} };
}

# Ranges as parse_reference() makes them, by the Slavonic numbers => the same in that version's
# numbers, and whether anything changed. A range may gain a seventh item, the set of verses.
sub convert {
	my ($version, $book, $ranges) = @_;
	my ($changed, @out);
	for my $r (@$ranges) {
		my ($c1, $v1, $p1, $c2, $v2, $p2) = @$r;
		if ($v2 >= 9**9 || !grep { _chapter($version, $book, $_) } $c1 .. $c2) { push @out, $r; next }
		for my $c ($c1 .. $c2) {
			my ($lo, $hi) = ($c == $c1 ? $v1 : 0, $c == $c2 ? $v2 : 9**9 - 1);
			my ($to, $last) = _chapter($version, $book, $c);
			if (!$to) { push @out, [ $c, $lo, $c == $c1 ? $p1 : '', $c, $hi, $c == $c2 ? $p2 : '' ]; next }
			$hi = $last if $hi > $last && $c != $c2;
			for my $v ($lo .. $hi) {
				my $part = $c == $c1 && $v == $v1 && $p1 ? $p1 : $c == $c2 && $v == $v2 ? $p2 : '';
				my $own = $part && $to->{"$v$part"};
				$part = '' if $own;    # the part is a verse of its own there
				$own ||= $to->{$v} || [ [ $c, $v, 1 ] ];
				$changed = 1 if @$own != 1 || $own->[0][0] != $c || $own->[0][1] != $v || $own->[0][2] != 1;
				for (@$own) {
					my ($oc, $ov, $set) = @$_;
					my $prev = $out[-1];
					next if $prev && $prev->[6] && $prev->[6] == $set && $prev->[3] == $oc && $prev->[4] == $ov;    # two verses in one
					if ($prev && $prev->[6] && $prev->[6] == $set && $prev->[3] == $oc && $prev->[4] == $ov - 1) {
						@$prev[ 4, 5 ] = ($ov, $part);
					} else {
						push @out, [ $oc, $ov, $part, $oc, $ov, $part, $set ];
					}
				}
			}
		}
	}
	return (\@out, $changed);
}

# ranges => "38:31-34"
sub text {
	my ($chapter, @out) = (0);
	for (@{ $_[0] }) {
		my ($c1, $v1, $p1, $c2, $v2, $p2) = @$_;
		my $s = ($c1 == $chapter ? '' : "$c1:") . ($v1 || 1) . $p1;
		$s .= '-' . ($c2 == $c1 ? '' : "$c2:") . ($v2 >= 9**9 - 1 ? 'end' : $v2) . $p2 if $c2 != $c1 || $v2 != $v1;
		$chapter = $c2;
		push @out, $s;
	}
	return join ', ', @out;
}

1;
