# prove -l t        (PONOMAR_DATA must point at .../Ponomar/languages)
use utf8;
use Mojo::Base -strict;
use Test::More;
use Test::Mojo;
use Mojo::File 'curfile';
$ENV{MOJO_LOG_LEVEL} = 'fatal';
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /findTopDown/ };
my $t = Test::Mojo->new(curfile->dirname->sibling('ponomar-api.pl'));

$t->get_ok('/v1/day/2026-04-12')->status_is(200)->header_is('Access-Control-Allow-Origin' => '*')
  ->json_is('/date/julian' => '2026-03-30')->json_is('/pascha/days_since' => 0)->json_is('/date/weekday' => 0);
$t->get_ok('/v1/day/2026-12-12?calendar=julian')->json_is('/date/gregorian' => '2026-12-25')->json_is('/tone/number' => 4);
# a saint keeps the rank although a later file has <SERVICE> without Type
$t->get_ok('/v1/day/2026-09-26?calendar=julian&lang=ru')->json_is('/rank' => 5)->json_is('/fasting/code' => '0011111');
# the day is the same when asked twice: transfers must not accumulate
my $once = $t->ua->get('/v1/day/2026-12-19')->res->body;
is $t->ua->get('/v1/day/2026-12-19')->res->body, $once, 'repeatable';
$t->get_ok('/v1/day/today?tz=Asia/Tokyo')->status_is(200);
for ([ '2026-02-30', 'bad_date' ], [ '0033-12-31', 'date_range' ], [ '0033-12-31?calendar=julian', 'date_range' ], [ '10000-01-01', 'bad_date' ], [ '+10000-01-01', 'bad_date' ], [ '+010001-02-29', 'bad_date' ], [ '+100000-01-01', 'date_range' ], [ '+000033-12-31', 'date_range' ], [ 'x', 'bad_date' ], [ 'today?tz=../passwd', 'bad_time_zone' ],
	 [ '2026-01-01?lang=xx', 'unknown_language' ], [ '2026-01-01?calendar=x', 'bad_calendar' ]) {
	$t->get_ok("/v1/day/$_->[0]")->status_is(400)->json_is('/code' => $_->[1])->header_is('Access-Control-Allow-Origin' => '*');
}

# the readable date is Gregorian before 1582 too
$t->get_ok('/v1/day/1500-01-01')->json_is('/date/display/gregorian' => 'Monday, January 01, 1500')->json_is('/date/julian' => '1499-12-23');
# the first and last years
$t->get_ok("/v1/day/$_")->status_is(200) for map { ($_, "$_?calendar=julian") } qw(0034-01-01 9999-12-31 +099999-12-31);
# years above 9999 have a sign and six digits, in and out
$t->get_ok('/v1/day/9999-12-31?calendar=julian')->json_is('/date/julian' => '9999-12-31')->json_is('/date/gregorian' => '+010000-03-13');
$t->get_ok("/v1/day/$_")->json_is('/date/julian' => '9999-12-31')->json_is('/date/gregorian' => '+010000-03-13')
  ->json_is('/date/display/gregorian' => 'Monday, March 13, 10000')->json_like('/pascha/gregorian' => qr/^(?:\d{4}|\+\d{6})-\d\d-\d\d$/) for qw(+010000-03-13 %2B010000-03-13);
$t->get_ok('/v1/day/+002026-12-25')->json_is('/date/gregorian' => '2026-12-25');
# the Julian calendar and Paschalion repeat every 532 years
for (10000, 54321, 99999) {
	my ($far, $near) = map { my $y = $_; [ map { my $r = $t->ua->get("/v1/day/$y-$_?calendar=julian")->result->json; delete $r->{date}; delete @{ $r->{pascha} }{qw(julian gregorian)}; $r } qw(01-20 04-20 09-14) ] }
		sprintf('+%06d', $_), 2000 + ($_ - 2000) % 532;
	ok $near->[0]{readings} && @{ $near->[0]{readings} }, 'has readings';
	is_deeply $far, $near, "AD $_";
}

# what the menologion page needs: whose reading it is, transfers in the weeks before Lent, the Gospel at matins
$t->get_ok('/v1/day/2020-02-11')->json_is('/readings/2/display' => 'II Pet 3:1-18')->json_like('/readings/2/occasion' => qr/Wednesday/)
  ->json_is('/readings/2/cycle' => 'movable')->json_is('/readings/4/cycle' => 'fixed')->json_is('/readings/0/service_name' => 'Liturgy');
# a reading of another week: the number in the name of the day changes, with its ending
for ([ en => 'Tuesday of the 30th Week after Pentecost' ], [ ru => 'Вторник 30-й седмицы по Пятидесятнице' ], [ fr => 'Mardi de la 30-me semaine après le Pentecôte' ],
	 [ 'zh-Hans' => '五旬节后第三十周瞻礼三' ], [ 'zh-Hant' => '五旬節後第三十周瞻禮三' ]) {
	my ($r) = grep { ($_->{effective_week} // 0) == 30 } @{ $t->ua->get("/v1/day/2026-12-29?lang=$_->[0]")->result->json->{readings} };
	is $r->{occasion}, $_->[1], "week 30, $_->[0]";
	is $r->{occasion_html}, 'Tuesday of the 30<sup>th</sup> Week after Pentecost', 'with markup' if $_->[0] eq 'en';
}
for ([ 1, 'st' ], [ 2, 'nd' ], [ 3, 'rd' ], [ 4, 'th' ], [ 11, 'th' ], [ 12, 'th' ], [ 13, 'th' ], [ 21, 'st' ], [ 22, 'nd' ], [ 23, 'rd' ], [ 30, 'th' ]) {
	is PonomarAPI::Day::_set_week('Monday of the 31<sup>st</sup> Week', $_->[0]), "Monday of the $_->[0]<sup>$_->[1]</sup> Week", "$_->[0]$_->[1]";
	is PonomarAPI::Day::_set_week('Monday of the 12th week', $_->[0]), "Monday of the $_->[0]$_->[1] week", "$_->[0]$_->[1], no markup";
}

my @first = @{ $t->ua->get('/v1/day/2026-09-01?calendar=julian')->result->json->{commemorations} };
is_deeply [ sort { $a cmp $b } keys %{ { map { ($_->{tradition} // 'general') => 1 } @first } } ], [qw(general greek roman russian)], 'traditions';
is +( grep { $_->{info} && ($_->{info}{repose} // '') eq '459' } @first )[0]{info}{place}, 'near Antioch in Syria', 'repose';
ok !(grep { !length $_->{name} } map { @{ $t->ua->get("/v1/day/$_?calendar=julian&lang=ru")->result->json->{commemorations} } } qw(2026-01-03 2026-12-24)), 'no empty names';

# a month for the grid agrees with its days
for my $q ('2026-02?calendar=julian', '2026-02', '2024-02', '+099999-12', '0034-01?lang=ru', '1900-02?calendar=julian') {
	$t->get_ok("/v1/month/$q")->status_is(200);
	my $m = $t->tx->res->json;
	my %n = ('2026-02?calendar=julian' => 28, '2026-02' => 28, '2024-02' => 29, '+099999-12' => 31, '0034-01?lang=ru' => 31, '1900-02?calendar=julian' => 29);
	is scalar @{ $m->{days} }, $n{$q}, "days of $q";
	my $lang = $q =~ /ru/ ? 'ru' : 'en';
	for (@{ $m->{days} }[ 0, 14, -1 ]) {
		my $d = $t->ua->get("/v1/day/$_->{julian}?calendar=julian&lang=$lang")->result->json;
		is_deeply [ @$_{qw(gregorian weekday rank)}, $_->{fasting}{code} ], [ $d->{date}{gregorian}, $d->{date}{weekday}, $d->{rank}, $d->{fasting}{code} ], $_->{julian};
	}
}
$t->get_ok("/v1/month/$_->[0]")->status_is(400)->json_is('/code' => $_->[1]) for [ '2026-13', 'bad_date' ], [ '0033-12', 'date_range' ], [ '2026-1', 'bad_month' ], [ '2026-01-01', 'bad_month' ], [ '2026-01?calendar=x', 'bad_calendar' ];

# lives
$t->get_ok('/v1/saints/3111?lang=ru')->status_is(200)->json_is('/name_language' => 'ru')->json_is('/page_url' => 'https://ponomar.net/lives.html?id=3111&lang=ru');
$t->get_ok('/v1/saints/09107')->status_is(200)->json_is('/id' => '09107');    # the zero matters
$t->get_ok('/v1/saints/999999999')->status_is(404)->json_is('/code' => 'no_saint');
$t->get_ok("/v1/saints/$_")->status_is(404) for 'x', '1.5', '..%2F1';
{
	require PonomarAPI::Saint;
	my $h = sub { PonomarAPI::Saint::html($_[0], 'en') };
	is $h->('<p>a<p>b <i>c</p>d'), '<p>a</p><p>b <i>c</i></p><p>d</p>', 'balanced';
	is $h->('<script>x</script><img src=x onerror=y> <p onclick="z">t & u < v</p>'), '<p>x </p><p>t &amp; u &lt; v</p>', 'only known tags';
	is $h->('see <a href="bible=Jn#14:23">John</a> <a href="comm=487">St</a> <a href="javascript:x">y</a>'),
		'<p>see <a href="https://ponomar.net/bible.html?lang=en&amp;book=Jn&amp;reading=14:23">John</a> <a href="https://ponomar.net/lives.html?id=487&amp;lang=en">St</a> y</p>', 'links';
	is $h->("one\n\ntwo"), '<p>one</p><p>two</p>', 'blank line';
}

# on a great feast (rank 7 or 8) that falls on a Sunday, only the Gospel of the feast is read at matins
{
	my $matins = sub { join '; ', map { "$_->{book} $_->{verses}" } grep { $_->{service} eq 'matins' } @{ $t->ua->get("/v1/day/$_[0]?calendar=julian&lang=" . ($_[1] // 'en'))->res->json->{readings} } };
	for my $lang (qw(en ru fr el zh-Hans)) {
		is $matins->('2031-09-08', $lang), 'Lk 1:39-49, 56', "Nativity of the Theotokos on a Sunday, $lang";
		is $matins->('2032-02-02', $lang), 'Lk 2:25-32', "Meeting of the Lord on a Sunday, $lang";
		is $matins->('2033-08-15', $lang), 'Lk 1:39-49, 56', "Dormition on a Sunday, $lang";
		is $matins->('2029-08-06', $lang), 'Lk 9:28b-36', "Transfiguration on a Sunday, $lang";
		is $matins->('2033-11-21', $lang), 'Lk 1:39-49, 56', "Entry into the Temple on a Sunday, $lang";
		is $matins->('2028-12-25', $lang), 'Mt 1:18-25', "Nativity on a Sunday, $lang";
		is $matins->('2030-03-25', $lang), 'Lk 1:39-49, 56', "Annunciation on a Sunday of Lent, $lang";
		is $matins->('2029-01-01', $lang), 'Jn 21:1-14', "Circumcision on a Sunday has the Sunday Gospel, $lang";
	}
	is $matins->('2058-03-25', $_), 'Mt 21:1-11, 15-17', "Annunciation on Palm Sunday, $_" for qw(en ru);
	is $matins->('2027-01-01'), 'Jn 10:9-16', 'St Basil on a weekday';
	is $matins->('2030-05-09'), 'Jn 10:1-9', 'a saint of rank 4 on a weekday';
	unlike $matins->('2033-05-09'), qr/Jn 10|;/, 'but not on a Sunday';
	is $matins->('2027-03-29'), 'Mt 28:16-20', 'an ordinary Sunday of Lent has one';
	is $matins->('2033-08-22'), 'Mt 28:16-20', 'an ordinary Sunday after Pentecost';
}

# ready-made links, and the calendar for other sites
$t->get_ok('/v1/day/2026-12-26?lang=ru')->json_hasnt('/commemorations/0/life_url')
  ->json_is('/commemorations/1/life_url' => 'https://ponomar.net/lives.html?id=3111&lang=ru')
  ->json_is('/readings/0/url' => 'https://ponomar.net/bible.html?lang=ru&book=Mt&reading=10:16-22');
$t->get_ok('/calendar.js')->status_is(200)->content_type_like(qr/javascript/)->header_is('Access-Control-Allow-Origin' => '*');
$t->get_ok('/ru')->status_is(200)->content_type_like(qr{text/html})->element_exists('html[lang=ru]');
$t->get_ok('/typicon.woff2')->status_is(200)->header_is('Access-Control-Allow-Origin' => '*');

# search engines list the guides but not raw JSON
$t->get_ok($_)->header_is('X-Robots-Tag' => 'noindex', "$_ is not listed") for '/v1/day/2026-12-26', '/v1/month/2026-12', '/v1/saints/3111', '/v1/paschalion?start=2026', '/v1/bible/versions', '/v1/day/x', '/no-such-page', '/openapi.json';
$t->get_ok($_)->header_is('X-Robots-Tag' => undef, "$_ may be listed") for '/', '/ru', '/calendar.js';

$t->post_ok('/v1/day/today')->status_is(405);
$t->get_ok('/')->status_is(200);
$t->get_ok('/openapi.json')->status_is(200);
done_testing;
