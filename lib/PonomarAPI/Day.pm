package PonomarAPI::Day;

# One day of the church calendar as data: what cgi-bin/julian.cgi prints, for any date.
# To add more later, add a key to the hash that day() returns: clients ignore keys they do not know.

use strict;
use warnings;
use utf8;
use POSIX ();
use Ponomar;
use Ponomar::JDate;
use Ponomar::Util;
use Ponomar::I18n;
use PonomarAPI::Saint;

# No Paschalion before AD 34
use constant { MIN_YEAR => 34, MAX_YEAR => 99999 };

# API language tag => directory of the Ponomar data
our %LANG = (
	'en' => 'en', 'ru' => 'cu/ru', 'fr' => 'fr', 'el' => 'el', 'zh-Hans' => 'zh/Hans', 'zh-Hant' => 'zh/Hant',
);
# the pages of the site that life_url and url lead to
my $SITE = ($ENV{PONOMAR_SITE_URL} || 'https://ponomar.net') =~ s{/+$}{}r;
my @WEEKDAYS = qw(sunday monday tuesday wednesday thursday friday saturday);
my @SERVICES = qw(prime terce sexte none vespers matins liturgy);
my @ICON_DIRS = qw(cu el zh en fr);

sub fail { die { status => $_[0], code => $_[1], detail => $_[2] } }

## also accepts the codes of the old CGI scripts (cu/ru, zh/Hans)
sub language {
	my $l = shift;
	return 'en' unless defined $l && length $l;
	return 'ru' if $l eq 'cu/ru';
	$l =~ s{/}{-}g;
	return $LANG{$l} ? $l : fail(400, 'unknown_language', 'Languages: ' . join(', ', sort keys %LANG) . '.');
}

## days since the epoch of either calendar, as the Julian Day Number of that date's noon
sub _jdn {
	my ($calendar, $y, $m, $d) = @_;
	my $k = int((14 - $m) / 12);
	my $yy = $y + 4800 - $k;
	my $n = $d + int((153 * ($m + 12 * $k - 3) + 2) / 5) + 365 * $yy + int($yy / 4);
	return $calendar eq 'julian' ? $n - 32083 : $n - int($yy / 100) + int($yy / 400) - 32045;
}

sub _from_jdn {
	my ($calendar, $jdn) = @_;
	my ($b, $c) = (0, $jdn + 32082);
	if ($calendar eq 'gregorian') {
		my $g = $jdn + 32044;
		$b = int((4 * $g + 3) / 146097);
		$c = $g - int(146097 * $b / 4);
	}
	my $d = int((4 * $c + 3) / 1461);
	my $e = $c - int(1461 * $d / 4);
	my $m = int((5 * $e + 2) / 153);
	return (100 * $b + $d - 4800 + int($m / 10), $m + 3 - 12 * int($m / 10), $e - int((153 * $m + 2) / 5) + 1);
}

## ISO 8601: 2026-12-25; from AD 10000 a sign and six digits, +010000-03-13, as JavaScript has it
sub iso {
	my @ymd = _from_jdn(@_);
	return sprintf $ymd[0] > 9999 ? '+%06d-%02d-%02d' : '%04d-%02d-%02d', @ymd;
}

## "2026-12-25" or "+012026-12-25" on the given calendar => Julian Day Number
sub parse_date {
	my ($date, $calendar) = @_;
	$calendar = 'gregorian' unless defined $calendar && length $calendar;
	$calendar =~ /^(?:gregorian|julian)$/ or fail(400, 'bad_calendar', 'calendar must be gregorian or julian.');
	$date =~ /^(\d{4}|\+\d{6})-(\d\d)-(\d\d)\z/a
		or fail(400, 'bad_date', 'Expected YYYY-MM-DD, +YYYYYY-MM-DD (years from 10000, such as +010000-03-13) or today.');
	my ($y, $m, $d) = (0 + $1, 0 + $2, 0 + $3);
	fail(400, 'date_range', 'Years ' . MIN_YEAR . ' to ' . MAX_YEAR . ' only.') if $y < MIN_YEAR || $y > MAX_YEAR;
	fail(400, 'bad_date', 'There is no such day.') if $m < 1 || $m > 12 || $d < 1;
	my $jdn = _jdn($calendar, $y, $m, $d);
	fail(400, 'bad_date', 'There is no such day.') unless join('-', _from_jdn($calendar, $jdn)) eq "$y-$m-$d";
	return $jdn;
}

## today's Julian Day Number in an IANA time zone (default UTC)
sub today {
	my $tz = shift;
	$tz = 'UTC' unless defined $tz && length $tz;
	$tz =~ m{^[A-Za-z0-9_+\-]+(?:/[A-Za-z0-9_+\-]+){0,2}$} && -f "/usr/share/zoneinfo/$tz"
		or fail(400, 'bad_time_zone', 'tz must be an IANA time zone such as Europe/Moscow.');
	local $ENV{TZ} = $tz;
	POSIX::tzset();
	my @t = localtime;
	delete $ENV{TZ};
	POSIX::tzset();
	return _jdn('gregorian', $t[5] + 1900, $t[4] + 1, $t[3]);
}

## Names carry a little markup (<sup>, <i>): plain text, plus safe HTML when there is any
sub name_fields {
	my ($key, $raw) = @_;
	(my $plain = $raw) =~ s{</?(?:sup|i|b)>}{}gi;
	my %out = ($key => $plain);
	if ($plain ne $raw) {
		my $html = $raw;
		$html =~ s/&/&amp;/g; $html =~ s/</&lt;/g; $html =~ s/>/&gt;/g; $html =~ s/"/&quot;/g;
		$html =~ s{&lt;(/?(?:sup|i|b))&gt;}{<\L$1>}gi;
		$out{"${key}_html"} = $html;
	}
	return %out;
}

## for a query string; the colons and commas of a reading may stay
sub _escape {
	my $s = shift;
	utf8::encode($s);
	$s =~ s/([^A-Za-z0-9_.:,\-])/sprintf '%%%02X', ord $1/ge;
	return $s;
}

## the pages of the site
sub life_url { my ($cid, $lang) = @_; return "$SITE/lives.html?id=$cid&lang=$lang" }
sub bible_url { my ($lang, $book, $verses) = @_; return "$SITE/bible.html?lang=$lang&book=" . _escape($book) . '&reading=' . _escape($verses) }

sub icons {
	my ($base, $cid, $url) = @_;
	my @found;
	return () unless $cid =~ /^\d+$/;
	for my $dir (@ICON_DIRS) {
		my $path = "$base$dir/icons/$cid";
		next unless -d $path;
		opendir my $dh, $path or next;
		push @found, map { "$url/icons/$dir/$cid/$_" } sort { ($a =~ /(\d+)/)[0] <=> ($b =~ /(\d+)/)[0] } grep { /^\d+\.jpg$/ } readdir $dh;
		closedir $dh;
	}
	return @found;
}

# Which calendar of saints a commemoration comes from, if not the general one (attribute Src)
my %TRADITION = (el => 'greek', G => 'greek', ru => 'russian', R => 'russian', la => 'roman');

## date and place of repose, where the data has them: "459", "c. 305", "4th century"
sub _info {
	my $i = shift or return;
	my %out;
	my ($when) = grep { defined && length } @$i{qw(ReposeDate ReposeYear ReposeCentury)};
	$when = sprintf '%04d-%02d-%02d', $3, $1, $2 if defined $when && $when =~ /^(\d+)-(\d+)-(\d{4})$/;
	$out{repose} = $when if defined $when;
	$out{year} = $i->{Year} if defined $i->{Year} && length $i->{Year};
	$out{place} = $i->{ReposePlace} if defined $i->{ReposePlace} && length $i->{ReposePlace};
	return %out ? (info => \%out) : ();
}

## Put another week number into the name of a day. English endings change with the number (31st, 30th);
## Chinese names have the number in characters: 十一, 二十, 廿一, 三十, 卅一.
sub _set_week {
	my ($name, $week) = @_;
	my $end = $week % 100 >= 11 && $week % 100 <= 13 ? 'th' : { 1 => 'st', 2 => 'nd', 3 => 'rd' }->{ $week % 10 } // 'th';
	return $name if $name =~ s/\d+((?:<sup>)?)(?:st|nd|rd|th)\b/$week$1$end/;
	return $name if $name =~ s/\d+/$week/;
	if ($week >= 1 && $week <= 39) {
		my @n = ('', map { chr hex } qw(4E00 4E8C 4E09 56DB 4E94 516D 4E03 516B 4E5D));
		my ($tens, $ones) = (int($week / 10), $week % 10);
		my $ten = "\x{5341}";
		my $number = ($ones ? ('', $ten, "\x{5EFF}", "\x{5345}")[$tens] : ('', $ten, "$n[2]$ten", "$n[3]$ten")[$tens]) . $n[$ones];
		$name =~ s/(\x{7B2C})[$n[1]$n[2]$n[3]$n[4]$n[5]$n[6]$n[7]$n[8]$n[9]$ten\x{5EFF}\x{5345}]+(?=\x{5468}|\x{4E3B}\x{65E5})/$1$number/;
	}
	return $name;
}

## Whose reading it is: the saint, the feast or the week. A reading moved from another day names that day,
## and one that is read out of turn names the week it belongs to. If any were moved here ($guests), the day's
## own readings have their full name too: "Tuesday of the 4th week after Pentecost", not "Tuesday".
sub _occasion {
	my ($s, $r, $week, $guests, $date, $dir) = @_;
	my $moved = $r->getSaint() ne $s->getKey('CId');
	$s = Ponomar::Saint->new(CId => $r->getSaint(), Src => 'nameonly', Date => $date, Lang => $dir, GS => 1) if $moved;
	my $name = $s->getKey('Name') or return;
	my $full = $name->{Nominative} || $name->{Short};
	return $name->{Genetive} || $name->{Short} || $full unless $guests || defined $week;
	return defined $full && defined $week ? _set_week($full, $week) : $full;
}

sub day {
	my ($jdn, $lang, $url) = @_;
	my $dir = $LANG{$lang};
	my $base = $Ponomar::Util::basepath;
	my ($y, $m, $d) = _from_jdn('julian', $jdn);
	my $date = Ponomar::JDate->new($m, $d, $y);
	my $day = Ponomar->new($date, $dir);
	my $bible = $day->loadBible();
	my $pascha = getPascha($y);

	# Sequential readings: suppress or transfer. Must run exactly once, since it changes the readings.
	my $rank = max(map { $_->getKey('Type') || 0 } $day->getSaints());
	for my $s ($day->getSaints('pentecostarion')) {
		my $id = $s->getKey('CId');
		next unless $id >= 9000 && $id <= 9315 || $id >= 9849 && $id < 9900;
		$_->execCommands($rank) for $s->getServices();
	}

	my (@saints, @readings);
	for my $s ($day->getSaints()) {
		my $name = $s->getKey('Name');
		next unless $name && defined $name->{Nominative} && $name->{Nominative} =~ /\S/;
		my $cid = $s->getKey('CId');
		my @icons = icons($base, $cid, $url);
		push @saints, {
			id    => "$cid",
			cycle => $s->getKey('Src') eq 'menaion' ? 'fixed' : 'movable',
			$s->getKey('Src') eq 'menaion' ? (life_url => life_url($cid, $lang), life_languages => [ PonomarAPI::Saint::life_languages($cid) ]) : (),
			name_fields('name', $name->{Nominative}),
			rank  => 0 + ($s->getKey('Type') || 0),
			$TRADITION{ $s->getKey('Menologion') // '' } ? (tradition => $TRADITION{ $s->getKey('Menologion') }) : (),
			_info($s->getKey('Info')),
			@icons ? (icons => \@icons) : (),
		};
	}

	# collected first: making more Ponomar objects, as _occasion does, must not get in the way of the rules above
	my @found;
	for my $service (@SERVICES) {
		for my $s ($day->getSaints()) {
			next unless $s->hasServices($service);
			for my $office ($s->getServices($service)) {
				my @r = grep { defined } $office->getReadings();
				my $guests = grep { $_->getSaint() ne $s->getKey('CId') } @r;
				push @found, [ $service, $s, $_, $guests ] for @r;
			}
		}
	}
	for (@found) {
		my ($service, $s, $r, $guests) = @$_;
		my ($book, $verses) = split /_(?=\S+(?:, ?\S+)*$)/, $r->getReading(), 2;
		(my $id = $book) =~ s/ /_/g;
		my $type = $r->getType();
		my $week = $r->getEffWeek();
		$week = undef unless defined $week && $week =~ /^\d+$/;
		my $gospel = $service eq 'matins' ? getMatinsGospel($r->getReading()) : undef;
		my $occasion = _occasion($s, $r, $week, $guests, $date, $dir);
		push @readings, {
			service  => $service,
			service_name => Ponomar::I18n::getLocaleKey($service, $dir),
			defined $type && $type =~ /^(?:apostol|gospel)$/ ? (type => $type) : (),
			book     => $id,
			verses   => $verses,
			url      => bible_url($lang, $id, $verses),
			display  => ($bible->getBookNameShort($book) // $book) . " $verses",
			defined $r->getPericope() ? (pericope => $r->getPericope()) : (),
			commemoration => '' . $r->getSaint(),
			cycle    => $s->getKey('Src') eq 'menaion' ? 'fixed' : 'movable',
			defined $occasion ? name_fields('occasion', $occasion) : (),
			defined $week ? (effective_week => 0 + $week) : (),
			$gospel ? (matins_gospel => 0 + $gospel) : (),
		};
	}

	my $tone = $day->{_tone};
	$tone = undef unless defined $tone && $tone =~ /^[1-8]$/;
	my $fast = $day->getFastingCode();

	# the icon of the day: that of the highest-ranked commemoration that has one
	# (julian.cgi sorted the other way and showed the least important saint)
	my %has = map { $_->{id} => $_->{icons} } grep { $_->{icons} } @saints;
	my @pref = @ICON_DIRS;
	my ($first) = split m{/}, $dir;
	push @pref, shift @pref while $pref[0] ne $first;
	my $icon;
	ICON: for my $s (sort { ($b->getKey('Type') || 0) <=> ($a->getKey('Type') || 0) } $day->getSaints()) {
		my $list = $has{ $s->getKey('CId') } or next;
		for my $l (@pref) { ($icon) = grep { m{/icons/$l/} } @$list; last ICON if $icon }
	}

	return {
		date => {
			gregorian => iso('gregorian', $jdn),
			julian    => iso('julian', $jdn),
			jdn       => $jdn,
			weekday   => 0 + $date->getDayOfWeek(),
			year_am   => 0 + $date->getYearAM(),
			display   => {
				weekday   => Ponomar::I18n::getLocaleKey($WEEKDAYS[ $date->getDayOfWeek() ], $dir),
				julian    => Ponomar::I18n::dateToString($date, $dir),
				gregorian => Ponomar::I18n::dateToStringGregorian($date, $dir),
			},
		},
		language => $lang,
		pascha => {
			days_since => $jdn - POSIX::floor($pascha->getJulianDay() + 0.5),
			julian     => iso('julian', POSIX::floor($pascha->getJulianDay() + 0.5)),
			gregorian  => iso('gregorian', POSIX::floor($pascha->getJulianDay() + 0.5)),
		},
		tone    => defined $tone ? { number => 0 + $tone, name => $day->getTone() } : undef,
		fasting => defined $fast ? { code => $fast, name => $day->getFastingInstructions() } : undef,
		rank    => 0 + $rank,
		commemorations => \@saints,
		readings => \@readings,
		icon    => $icon,
	};
}

## "2026-12" or "+012026-12" => every day of that month of either calendar, for a calendar grid
sub month {
	my ($month, $calendar, $lang) = @_;
	$month =~ /^(\d{4}|\+\d{6})-(\d\d)\z/a or fail(400, 'bad_month', 'Expected YYYY-MM, or +YYYYYY-MM for years from 10000.');
	$calendar = 'gregorian' unless defined $calendar && length $calendar;
	my $first = parse_date("$month-01", $calendar);
	my $dir = $LANG{$lang};
	my @days;
	for my $jdn ($first .. $first + 30) {
		my $own = iso($calendar, $jdn);
		last if index($own, "$month-") != 0;
		my ($y, $m, $d) = _from_jdn('julian', $jdn);
		my $day = Ponomar->new(Ponomar::JDate->new($m, $d, $y), $dir);
		my ($top) = sort { ($b->getKey('Type') || 0) <=> ($a->getKey('Type') || 0) }
			grep { my $n = $_->getKey('Name'); $n && $n->{Nominative} } $day->getSaints();
		my $fast = $day->getFastingCode();
		push @days, {
			gregorian => iso('gregorian', $jdn),
			julian    => iso('julian', $jdn),
			weekday   => ($jdn + 1) % 7,
			rank      => 0 + ($top ? $top->getKey('Type') || 0 : 0),
			$top ? name_fields('name', $top->getKey('Name')->{Nominative}) : (),
			fasting   => defined $fast ? { code => $fast, name => $day->getFastingInstructions() } : undef,
		};
	}
	return { month => $month, calendar => $calendar, language => $lang, days => \@days };
}

1;
