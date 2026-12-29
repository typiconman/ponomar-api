#!/usr/bin/env perl
# Are the readings of the day, with the Lucan jump, the same in the API as in the old menologion.cgi?
# Compares every day of the 532-year cycle, after which the Julian calendar and Pascha repeat.
#
#   PONOMAR_DATA=.../Ponomar/languages prove -v xt/lucan-jump.t        all of 1941-2472
#   ... perl xt/lucan-jump.t --from 2026 --to 2028 --lang ru           a part; also --jobs N, --no-cache
#
# The old side is not a rewrite: the code that prints the readings is cut out of menologion.cgi and run
# with the old library in cgi-bin/API (PONOMAR_OLD names the cgi-bin directory). Its HTML is then read back.
# The new side is PonomarAPI::Day::day(), what /v1/day answers, in the order in which menologion.html shows it.
# Compared for each reading: the service, the order, book, verses, pericope, and whose reading it is.
#
# The old script never passed the reader's "Lucan jump" setting to the library, so it always used the jump.
# This says whether the two agree, not whether both follow the Typicon.

use strict;
use warnings;
use utf8;
use Encode ();
use Test::More;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use Getopt::Long;
use POSIX qw(_exit);
use Time::HiRes qw(sleep time);

my %o = (from => 1941, to => 2472, lang => 'en', cache => 1);
GetOptions(\%o, 'from=i', 'to=i', 'lang=s', 'jobs=i', 'cache!') or die "Options: --from --to --lang --jobs --no-cache\n";
my $api = dirname(dirname(abs_path(__FILE__)));
my $old = $ENV{PONOMAR_OLD} || "$api/../public_html/cgi-bin";
my $data = ($ENV{PONOMAR_DATA} || die "Set PONOMAR_DATA to .../Ponomar/languages\n") =~ s{/*$}{/}r;
-f "${data}xml/bible.xml" or die "No xml/bible.xml in $data\n";
plan skip_all => "no menologion.cgi in $old" unless -f "$old/menologion.cgi";
$ENV{PONOMAR_DATA} = $data;
unless ($o{jobs}) {
	my $cores = () = do { open my $f, '<', '/proc/cpuinfo'; $f ? join('', <$f>) : '' } =~ /^processor/mg;
	$o{jobs} = $cores > 2 ? $cores : 2;
	POSIX::nice(10);    # anything else on the computer goes first
}
my %DIR = (en => 'en', ru => 'cu/ru', fr => 'fr', el => 'el', 'zh-Hans' => 'zh/Hans', 'zh-Hant' => 'zh/Hant');
my $dir = $DIR{ $o{lang} } or die "Languages: @{[ sort keys %DIR ]}\n";
my @years = ($o{from} .. $o{to}) or die "No years\n";
my $tmp = tempdir(CLEANUP => 1);
my $main = $$;

# ── both sides: the same files are read thousands of times, so remember what the parser found in each.
# The fasting rules are skipped: they set nothing but the fast. --no-cache turns both off, to check them. ──

sub remember_files {
	require XML::Parser;
	my $parse = XML::Parser->can('parsefile');
	my %seen;
	no warnings qw(redefine once);
	*XML::Parser::parsefile = sub {
		my ($self, $file) = @_;
		return 1 if $file =~ m{/Commands/Fasting\.xml$};
		my $events = $seen{$file} ||= do {
			my @e;
			$parse->(XML::Parser->new(Handlers => {
				(map { my $k = $_; $k => sub { shift; push @e, [ $k, @_ ] } } qw(Start End)),
				Char => sub { if (@e && $e[-1][0] eq 'Char') { $e[-1][1] .= $_[1] } else { push @e, [ 'Char', $_[1] ] } },
			}), $file);
			\@e;
		};
		my $h = $self->{Handlers};
		for (@$events) { my ($k, @a) = @$_; $h->{$k}->($self, @a) if $h->{$k} }
		return 1;
	};
}

# ── the old side ──

sub old_side {
	unshift @INC, "$old/API";
	unless (eval { require File::ShareDir; 1 }) {    # Util.pm loads it but does not need it
		$INC{'File/ShareDir.pm'} = 1;
		no warnings 'once';
		*File::ShareDir::import = sub { no strict 'refs'; *{ caller() . '::dist_dir' } = sub { die } };
	}
	eval q{package OldPage; use Ponomar; use Ponomar::Util; use Ponomar::I18n; use Ponomar::JDate; 1} or die $@;
	{ no warnings 'once'; $Ponomar::Util::basepath = $data }
	Ponomar::I18n::load("$old/API/Ponomar/locales.yml");    # Ponomar.pm does this in an INIT block, too late here

	open my $fh, '<', "$old/menologion.cgi" or die $!;
	my $cgi = do { local $/; <$fh> };
	my ($format) = $cgi =~ /^(sub formatScriptureReading \{.*?^\})/ms or die "formatScriptureReading not found\n";
	my ($readings) = $cgi =~ /^#+ BEGIN SCRIPTURE MEGA-SORTING ALGORITHM #+\n(.*?)^#+ DEBUGGING INFORMATION/ms or die "the readings not found\n";
	my $page = eval qq{
		package OldPage; no utf8; use strict; use bytes; no warnings;
		our (\$bible, \$language, \%language_data);
		$format
		sub { my (\$today, \$ponomar) = \@_; $readings }
	} or die "menologion.cgi: $@";
	{
		no warnings 'once';
		$OldPage::language = $dir;
		$OldPage::language_data{29} = '';
		$OldPage::bible = Ponomar::Bible->new(Lang => $dir);
	}
	return sub {
		my ($jdn) = @_;
		my ($y, $m, $d) = split /-/, date($jdn);
		my $date = Ponomar::JDate->new(0 + $m, 0 + $d, 0 + $y);    # as menologion.cgi makes it
		my $html = '';
		open my $out, '>', \$html or die $!;
		my $was = select $out;
		my $ok = eval { $page->($date, Ponomar->new($date, $dir)); 1 };    # as menologion.cgi calls it
		select $was;
		close $out;
		die $@ unless $ok;
		return read_page(Encode::decode('UTF-8', $html, sub { chr shift }));    # the script prints some letters as Latin-1
	};
}

## the printed page => [service, book, verses, pericope, whose]
sub read_page {
	my $html = shift;
	my @found;
	my %service = map { Ponomar::I18n::getLocaleKey($_, $dir) => $_ } qw(prime terce sexte none vespers matins liturgy);
	for my $line (split /<BR>/, $html) {
		my ($name, $rest) = $line =~ m{<B>(.*?)</B>: (.*)}s or next;
		my $service = $service{$name} // die "Service '$name'?\n";
		my @open;    # readings still waiting for a name
		my @pieces = split /(<A Href="JavaScript:doReadings\('[^']*', '[^']*'\);">[^<]*<\/A>)/, $rest;
		shift @pieces;
		while (my ($link, $after) = splice @pieces, 0, 2) {
			my ($book, $verses) = $link =~ /doReadings\('([^']*)', '([^']*)'\)/;
			my $r = [ $service, $book, $verses, $after =~ s/^ \(§ ((?:[^()]|\([^()]*\))*)\)// ? $1 : '', undef ];
			push @found, $r;
			push @open, $r;
			$after =~ s/^ \Q$_\E// for grep { defined && length } map { Ponomar::I18n::getLocaleKey("MG$_", $dir) } reverse 1 .. 11;
			if ($after =~ /^ \((.*?)\); (?:\((.*)\); )?/s || $after =~ /^; (?: \((.*)\); )/s) {
				my $whose = plain($1);
				$_->[4] = $whose for @open;
				@open = ();
			}
			elsif ($after =~ /^; ; /) { @open = () }    # the page moves on without a name
		}
	}
	return \@found;
}

sub plain { my $s = shift // ''; $s =~ s{</?(?:sup|i|b)>}{}gi; return $s }

# ── the new side ──

sub new_side {
	unshift @INC, "$api/lib";
	require PonomarAPI::Day;
	{    # not about the readings, and slow: the same answer each time for the same saint
		no warnings 'redefine';
		my (%lives, %icons);
		my ($l, $i) = (\&PonomarAPI::Saint::life_languages, \&PonomarAPI::Day::icons);
		*PonomarAPI::Saint::life_languages = sub { @{ $lives{ $_[0] } ||= [ $l->(@_) ] } };
		*PonomarAPI::Day::icons = sub { @{ $icons{ $_[1] } ||= [ $i->(@_) ] } };
	}
	my %order; @order{qw(prime terce sexte none vespers matins liturgy)} = 0 .. 6;
	return sub {
		my $day = PonomarAPI::Day::day($_[0], $o{lang}, 'x');
		my @r = @{ $day->{readings} };
		# menologion.js: on Saturday the readings of the saint come first
		@r = sort { $order{ $a->{service} } <=> $order{ $b->{service} } || ($a->{cycle} ne 'fixed') <=> ($b->{cycle} ne 'fixed') } @r
			if $day->{date}{weekday} == 6;
		return [ map { [ $_->{service}, $_->{book}, $_->{verses}, $_->{pericope} // '', $_->{occasion} // '' ] } @r ];
	};
}

# ── the work, one process a year; it starts with a year done, so that the files are already read ──

sub jdn { my ($y, $m, $d) = @_; my $k = $m < 3 ? 1 : 0; my $yy = $y + 4800 - $k; return $d + int((153 * ($m + 12 * $k - 3) + 2) / 5) + 365 * $yy + int($yy / 4) - 32083 }

sub year_file {
	my ($side, $code, $y) = @_;
	my $text = '';
	for my $jdn (jdn($y, 1, 1) .. jdn($y, 12, 31)) {
		$text .= join("\x1e", map { join "\x1f", map { $_ // "\x00" } @$_ } @{ $code->($jdn) }) . "\n";
	}
	return $text;
}

sub side {
	my ($side, $jobs) = @_;
	$SIG{__WARN__} = sub { };    # the old library is noisy; what matters is compared
	remember_files() if $o{cache};
	my $code = $side eq 'old' ? old_side() : new_side();
	year_file($side, $code, $years[0]) if $o{cache} && @years > 3;
	my %busy;
	my $reap = sub { my $p = waitpid -1, 0; my $y = delete $busy{$p}; die "$side $y failed\n" if $? };
	for my $y (@years) {
		$reap->() while keys %busy >= $jobs;
		my $pid = fork // die "fork: $!";
		unless ($pid) {
			my $text = eval { year_file($side, $code, $y) };
			if ($@) { print STDERR "# $side, $y: $@"; _exit(1) }
			open my $f, '>:utf8', "$tmp/$side.$y.part" or _exit(1);
			print $f $text; close $f or _exit(1);
			rename "$tmp/$side.$y.part", "$tmp/$side.$y" or _exit(1);
			_exit(0);
		}
		$busy{$pid} = $y;
	}
	$reap->() while %busy;
}

my %pid;
for (map { [ $_ => int(($o{jobs} + 1) / 2) ] } qw(old new)) {
	my $pid = fork // die "fork: $!";
	unless ($pid) { eval { side(@$_); 1 } or do { print STDERR "# $@"; _exit(1) }; _exit(0) }
	$pid{$pid} = $_->[0];
}
$SIG{INT} = $SIG{TERM} = sub { kill TERM => keys %pid if $$ == $main; exit 1 };

# ── the comparison ──

binmode $_, ':utf8' for Test::More->builder->output, Test::More->builder->failure_output, Test::More->builder->todo_output;
my @NAMES = ('service', 'book', 'verses', 'pericope', 'whose reading it is');
my (%total, $start, %dead);
$start = time;

sub slurp { open my $f, '<:utf8', $_[0] or die "$_[0]: $!"; local $/; return <$f> }
sub show {    # the readings of one side, without those that are the same on the other
	my ($mine, $other) = @_;
	my @out;
	for my $i (0 .. $#$mine) {
		next if @$mine == @$other && ($mine->[$i] =~ tr/ /_/r) eq ($other->[$i] =~ tr/ /_/r);
		my @f = split /\x1f/, $mine->[$i], -1;
		push @out, "$f[0] $f[1] $f[2]" . (length $f[3] ? " (§ $f[3])" : '') . ($f[4] ne "\x00" ? " [$f[4]]" : '');
	}
	return join('; ', @out) || 'nothing';
}

## The old page put another week number into a name but kept the English ending ("30st week"), and left
## Chinese numerals as they were, so that the week was wrong. The API is right; do not report these.
sub known_errors {
	my ($was, $is) = @_;
	$was =~ s{(\d+)(?:st|nd|rd|th)\b}{$1 . ($1 % 100 >= 11 && $1 % 100 <= 13 ? 'th' : { 1 => 'st', 2 => 'nd', 3 => 'rd' }->{ $1 % 10 } // 'th')}e if $o{lang} eq 'en';
	if ($o{lang} =~ /^zh/) { s/第[一二三四五六七八九十廿卅]+(?=周|主日)/第#/ for $was, $is }
	return ($was, $is);
}

## When a great feast falls on a Sunday, the old page printed the Gospel of the Sunday at matins, too. Only that
## of the feast is read. Leaves out the former if the new side has only the latter.
sub without_sunday_gospel {
	my ($was, $is) = @_;
	my $gospel = qr/^matins\x1f(?:Mt\x1f28:16-20|Mk\x1f16:(?:1-8|9-20)|Lk\x1f24:(?:1-12|12-35|36-53)|Jn\x1f(?:20:(?:1-10|11-18|19-31)|21:(?:1-14|15-25)))\x1f/;
	return @$was unless grep { /^matins\x1f/ } @$is and !grep { /$gospel/ } @$is;
	return grep { !/$gospel/ } @$was;
}

## The Apostle James, St. Epiphanius and the Apostle Simon have no readings on a day of rank 5 or more, such as
## Ascension (dRank < 5 in the data). The old page did not know the rank and printed them.
sub without_displaced {
	my ($was, $is) = @_;
	my %is = map { $_ => 1 } @$is;
	return grep { $is{$_} || !/^liturgy\x1f(?:Acts\x1f12:1-11|Lk\x1f5:1b-11|Heb\x1f7:26-8:2|Mt\x1f5:14-19|I[ _]Cor\x1f4:9-16|Mt\x1f13:53-58)\x1f/ } @$was;
}

for my $y (@years) {
	my @f = ("$tmp/old.$y", "$tmp/new.$y");
	until (-f $f[0] && -f $f[1]) {
		while ((my $p = waitpid -1, POSIX::WNOHANG()) > 0) { $dead{ $pid{$p} } = $? if $?; delete $pid{$p} }
		if (%dead || !%pid && !(-f $f[0] && -f $f[1])) { kill TERM => keys %pid; BAIL_OUT("the @{[ join ' and ', sort keys %dead ]} side stopped before finishing $y") }
		sleep 0.1;
	}
	my @day = map { [ split /\n/, slurp($_), -1 ] } @f;
	unlink @f;
	my @wrong;
	push @wrong, "different number of days" if @{ $day[0] } != @{ $day[1] };
	my $jdn = jdn($y, 1, 1);
	for my $n (0 .. $#{ $day[0] } - 1) {
		my ($a, $b) = map { $_->[$n] // '' } @day;
		$total{days}++;
		my @a = split /\x1e/, $a; my @b = split /\x1e/, $b;
		$total{readings} += @a;
		$total{empty}++ unless @a;
		@a = without_sunday_gospel(\@a, \@b) if ($jdn + $n + 1) % 7 == 0 && @a > @b;
		@a = without_displaced(\@a, \@b) if @a > @b;
		my %bad;
		if (@a != @b) { $bad{'number of readings'} = 1 }
		else {
			for my $i (0 .. $#a) {
				my @x = split /\x1f/, $a[$i], -1; my @z = split /\x1f/, $b[$i], -1;
				$x[1] =~ tr/ /_/; $z[1] =~ tr/ /_/;
				if ($x[4] eq "\x00") { $total{unnamed}++; $x[4] = $z[4] }    # the old page did not say whose it is
				($x[4], $z[4]) = known_errors($x[4], $z[4]) if $x[4] ne $z[4];
				$x[$_] eq $z[$_] or $bad{ $NAMES[$_] } = 1 for 0 .. 4;
			}
		}
		next unless %bad;
		$total{differ}++;
		$total{kind}{$_}++ for keys %bad;
		push @wrong, sprintf "%s Old Style: %s\n     old: %s\n     new: %s", date($jdn + $n), join(', ', sort keys %bad), show(\@a, \@b), show(\@b, \@a);
	}
	ok !@wrong, "year $y";
	diag(join "\n", (map { "  $_" } @wrong[ 0 .. ($#wrong > 4 ? 4 : $#wrong) ]), @wrong > 5 ? "  and " . (@wrong - 5) . " more days" : ()) if @wrong;
}
waitpid $_, 0 for keys %pid;
note sprintf '%d days, %d readings compared in %d years (%s) in %d s; days without readings: %d; readings that the old page left without a name: %d',
	@total{qw(days readings)}, scalar @years, $o{lang}, time - $start, $total{empty} // 0, $total{unnamed} // 0;
diag "$total{differ} days differ: " . join ', ', map { "$_ on $total{kind}{$_}" } sort keys %{ $total{kind} } if $total{differ};
done_testing;

sub date {    # Julian Day Number => year-month-day of the Julian calendar
	my $c = $_[0] + 32082; my $d = int((4 * $c + 3) / 1461); my $e = $c - int(1461 * $d / 4); my $m = int((5 * $e + 2) / 153);
	return sprintf '%04d-%02d-%02d', $d - 4800 + int($m / 10), $m + 3 - 12 * int($m / 10), $e - int((153 * $m + 2) / 5) + 1;
}
