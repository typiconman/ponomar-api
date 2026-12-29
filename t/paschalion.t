# prove -l t        (PONOMAR_DATA must point at .../Ponomar/languages)
use utf8;
use Mojo::Base -strict;
use Test::More;
use Test::Mojo;
use Mojo::File 'curfile';
$ENV{MOJO_LOG_LEVEL} = 'fatal';
my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };
my $t = Test::Mojo->new(curfile->dirname->sibling('ponomar-api.pl'));
my $url = '/v1/paschalion';

$t->get_ok("$url?start=2026&stop=2027")->status_is(200)->header_is('Access-Control-Allow-Origin' => '*')
  ->json_is('/start' => 2026)->json_is('/stop' => 2027)->json_hasnt('/years/2')
  ->content_like(qr/"year":2026\b/)->content_like(qr/"indiction":4\b/)
  ->json_is('/years/0/year_am' => 7534)
  ->json_is('/years/0/pascha' => { julian => '2026-03-30', gregorian => '2026-04-12' })
  ->json_is('/years/0/feasts/publican_and_pharisee/gregorian' => '2026-02-01')
  ->json_is('/years/0/feasts/pentecost/gregorian' => '2026-05-31')
  ->json_is('/years/0/apostles_fast_days' => 35)
  ->json_is('/years/0/astronomical/gregorian_easter/gregorian' => '2026-04-05')
  ->json_is('/years/0/astronomical/easter/revised_julian' => '2026-04-05')
  ->json_like('/years/0/astronomical/full_moon/time' => qr/^\d\d:\d\d$/);
# the day of Pascha agrees with /v1/day
$t->get_ok('/v1/day/2026-04-12')->json_is('/pascha/days_since' => 0);

# one year, and where each part begins and ends
sub one { return $t->ua->get("$url?start=$_[0]")->result->json->{years} }
is scalar @{ one(34) }, 1, 'stop is optional';
is one(312)->[0]{typicon}, undef, 'no indiction before 313';
is one(313)->[0]{typicon}{indiction}, 1, 'the first indiction';
is one($_)->[0]{astronomical}, undef, "no astronomy in $_" for 999, 3001;
ok one($_)->[0]{astronomical}{full_moon}, "astronomy in $_" for 1000, 3000;
is one(1582)->[0]{astronomical}{gregorian_easter}, undef, 'no Gregorian Easter in 1582';
is one(1583)->[0]{astronomical}{gregorian_easter}{gregorian}, '1583-04-10', 'Gregorian Easter in 1583';
is one(1922)->[0]{astronomical}{easter}{revised_julian}, undef, 'no Revised Julian date in 1922';
ok one(1923)->[0]{astronomical}{easter}{revised_julian}, 'Revised Julian date in 1923';
is one(99999)->[0]{pascha}{gregorian}, '+100001-05-06', 'far years as in /v1/day';
is length one(2026)->[0]{typicon}{key_of_boundaries}, 1, 'the key is one letter';
is one(2026)->[0]{typicon}{epact}{coptic_month}, 'Ⲡⲁⲣⲉⲙϩⲁⲧ', 'Coptic month';

$t->get_ok("$url?start=2000&stop=2099")->status_is(200)->json_has('/years/99');
for ([ '', 'bad_year' ], [ '?stop=2000', 'bad_year' ], [ '?start=x', 'bad_year' ], [ '?start=-5', 'bad_year' ], [ '?start=2000.5', 'bad_year' ],
	 [ '?start=33', 'year_range' ], [ '?start=99999&stop=100000', 'year_range' ], [ '?start=2001&stop=2000', 'year_order' ],
	 [ '?start=2000&stop=2100', 'too_many_years' ]) {
	$t->get_ok("$url$_->[0]")->status_is(400)->json_is('/code' => $_->[1]);
}
is_deeply \@warnings, [], 'no warnings';
done_testing;
