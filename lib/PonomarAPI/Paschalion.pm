package PonomarAPI::Paschalion;

# The paschalion for a span of years: the three tables of paschalion.html as data.
# The computations are those of the Ponomar library, put together as in cgi-bin/paschalion.cgi.

use strict;
use warnings;
use utf8;
use POSIX qw(floor);
use Ponomar::JDate;
use Ponomar::Util ();
use PonomarAPI::Day;

use constant {
	MIN_YEAR => PonomarAPI::Day::MIN_YEAR, MAX_YEAR => PonomarAPI::Day::MAX_YEAR, MAX_SPAN => 100,
	TYPICON_FROM => 313,                                  # the indiction is reckoned from 312
	ASTRONOMY_FROM => 1000, ASTRONOMY_TO => 3000,         # Meeus's formula for the equinox
	GREGORIAN_FROM => 1583, REVISED_JULIAN_FROM => 1923,  # calendars that did not exist earlier
	JERUSALEM => 35.2298 * 4 / 60 / 24,                   # local mean solar time, in days
};

sub fail { die { status => 400, code => $_[0], detail => $_[1] } }

sub years {
	my ($start, $stop) = @_;
	$stop = $start unless defined $stop && length $stop;
	for ($start, $stop) {
		fail('bad_year', 'start and stop must be whole numbers, such as start=2026&stop=2051.') unless defined && /^\d{1,9}\z/a;
	}
	($start, $stop) = (0 + $start, 0 + $stop);
	fail('year_range', 'Years ' . MIN_YEAR . ' to ' . MAX_YEAR . ' only.') if $start < MIN_YEAR || $stop > MAX_YEAR && $stop >= $start;
	fail('year_order', 'stop cannot be earlier than start.') if $stop < $start;
	fail('too_many_years', 'At most ' . MAX_SPAN . ' years at a time.') if $stop - $start >= MAX_SPAN;
	return { start => $start, stop => $stop, years => [ map { year($_) } $start .. $stop ] };
}

## the Julian Day Number of the day in which a moment falls
sub _jdn { return floor($_[0]->getJulianDay() + 0.5) }

sub _date {
	my $jdn = shift;
	return { julian => PonomarAPI::Day::iso('julian', $jdn), gregorian => PonomarAPI::Day::iso('gregorian', $jdn) };
}

sub year {
	my $y = shift;
	my $pascha = _jdn(Ponomar::Util::getPascha($y));
	return {
		year    => $y,
		year_am => $y + 5508,
		pascha  => _date($pascha),
		feasts  => {
			publican_and_pharisee => _date($pascha - 70),
			forgiveness_sunday    => _date($pascha - 49),
			palm_sunday           => _date($pascha - 7),
			ascension             => _date($pascha + 39),
			pentecost             => _date($pascha + 49),
		},
		apostles_fast_days => _jdn(Ponomar::JDate->new(6, 29, $y)) - ($pascha + 56),
		typicon      => $y >= TYPICON_FROM ? _typicon($y) : undef,
		astronomical => $y >= ASTRONOMY_FROM && $y <= ASTRONOMY_TO ? _astronomical($y) : undef,
	};
}

sub _typicon {
	my $y = shift;
	my $epact = Ponomar::Util::getEpacta($y);
	my ($m, $d) = $epact <= 5 ? (3, $epact + 26) : $epact < 24 ? (4, $epact - 5) : (3, $epact - 4);
	return {
		indiction         => 0 + Ponomar::Util::getIndiction($y),
		solar_cycle       => 0 + Ponomar::Util::getSolarCycle($y),
		concurrent        => 0 + Ponomar::Util::getConcurrent($y),
		lunar_cycle       => 0 + Ponomar::Util::getLunarCycle($y),
		foundation        => 0 + Ponomar::Util::getFoundation($y),
		epact             => {
			number       => 0 + $epact,
			coptic_month => $epact <= 23 ? 'Ⲫⲁⲣⲙⲟⲩⲑⲓ' : 'Ⲡⲁⲣⲉⲙϩⲁⲧ',
			%{ _date(_jdn(Ponomar::JDate->new($m, $d, $y))) },
		},
		key_of_boundaries => Ponomar::Util::getKeyOfBoundaries($y),
	};
}

## Dynamical Time => local mean solar time at the Holy Sepulchre
sub _jerusalem {
	my $t = shift;
	return Ponomar::JDate->new($t->getJulianDay() - Ponomar::Util::getDeltaT($t) / 86400 + JERUSALEM);
}

sub _moment {
	my $t = shift;
	return { %{ _date(_jdn($t)) }, time => sprintf('%02d:%02d', $t->getHour(), $t->getMinute()) };
}

sub _astronomical {
	my $y = shift;
	my $equinox = Ponomar::Util::getVernalEquinox($y);
	my ($from, $moon) = ($equinox, Ponomar::Util::getNextFullMoon($equinox));
	while ($moon->getJulianDay() < $equinox->getJulianDay()) {
		$from = $from->addDays(1);
		$moon = Ponomar::Util::getNextFullMoon($from);
	}
	$moon = _jerusalem($moon);

	# the Sunday after the day of the full moon
	my $easter = _jdn($moon);
	$easter += 7 - ($easter + 1) % 7;
	my $e = Ponomar::JDate->new($easter - 0.5);
	return {
		vernal_equinox   => _moment(_jerusalem($equinox)),
		full_moon        => _moment($moon),
		easter           => {
			%{ _date($easter) },
			revised_julian => $y < REVISED_JULIAN_FROM ? undef
				: sprintf('%04d-%02d-%02d', $e->getMilankovichYear(), $e->getMilankovichMonth(), $e->getMilankovichDay()),
		},
		gregorian_easter => $y < GREGORIAN_FROM ? undef : _date(_jdn(Ponomar::Util::getGregorianEaster($y))),
		passover         => _date(_jdn(Ponomar::Util::getPassover($y))),
	};
}

1;
