# prove -l t        (PONOMAR_DATA must point at .../Ponomar/languages)
use utf8;
use Mojo::Base -strict;
use Test::More;
use Test::Mojo;
use Mojo::File 'curfile';
$ENV{MOJO_LOG_LEVEL} = 'fatal';
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /findTopDown/ };
my $t = Test::Mojo->new(curfile->dirname->sibling('ponomar-api.pl'));

sub verses { my ($q) = @_; my $j = $t->ua->get("/v1/bible/passage?$q")->res->json; join ' ', map { "$_->{chapter}:" . ($_->{verse} // '-') . ($_->{part} // '') } @{ $j->{verses} } }
is verses('book=Lk&reading=6:17-23a'), '6:17 6:18 6:19 6:20 6:21 6:22 6:23a', 'part of a verse';
is verses('version=cu/ru/bible/synod&book=Job&reading=42:16-17'), '42:16 42:17', 'no notes in a reading';
is verses('version=el/bible/spt&book=Mt&reading=27:46-47'), '27:46 27:- 27:47', 'unnumbered line kept';
is verses('version=el/bible/spt&book=Lk&reading=9:42-43a'), '9:42 9:43a', 'not the second half';
is verses('book=Mt&reading=10:1,5-8'), '10:1 10:5 10:6 10:7 10:8', 'no space after the comma';
is verses('book=I%20Pet&reading=1:1-2, 10-12, 2:6-7'), '1:1 1:2 1:10 1:11 1:12 2:6 2:7', 'several ranges';
is verses('book=Mt&reading=4:25-5:2'), '4:25 5:1 5:2', 'across chapters';
$t->get_ok('/v1/bible/passage?lang=cu/ru&book=II Cor&reading=6')->json_is('/version/id' => 'cu/bible/elis')
  ->json_is('/previous/chapter' => 5)->json_is('/next/chapter' => 7)->json_is('/verses/0/runs/0/rubric' => '(Зача́ло 181)');
$t->get_ok('/v1/bible/passage?book=Gen&reading=1')->json_is('/previous' => undef);
$t->get_ok('/v1/bible/passage?book=Gen&reading=50')->json_is('/next/book' => 'Ex');
for ([ 'version=../x', 404 ], [ 'book=../Gen', 404 ], [ 'reading=1-40', 400 ], [ 'reading=5:9-3', 400 ], [ 'reading=99', 404 ]) {
	$t->get_ok("/v1/bible/passage?$_->[0]")->status_is($_->[1])->json_has('/code');
}
# every version: the catalog survives being listed, and each neighbor can be opened
for my $v (@{ $t->ua->get('/v1/bible/versions')->res->json->{versions} }) {
	my $url = "/v1/bible/books?version=$v->{id}";
	my $first = $t->ua->get($url)->res->body;
	is $t->ua->get($url)->res->body, $first, "$v->{id}: same list twice";
	my @books = @{ $t->ua->get($url)->res->json->{books} };
	cmp_ok scalar @books, '>', 15, "$v->{id}: has books";
	is scalar(grep { !defined $_->{id} || !@{ $_->{chapters} } } @books), 0, "$v->{id}: books are whole";
	my ($q, $n) = ({ book => $books[0]{id}, chapter => $books[0]{chapters}[0] }, 0);
	while ($q && $n < 60) {
		my $j = $t->ua->get('/v1/bible/passage' => form => { version => $v->{id}, book => $q->{book}, reading => $q->{chapter} })->res->json;
		last unless $j->{verses};
		$n++;
		$q = $j->{next};
	}
	is $n, 60, "$v->{id}: sixty chapters in a row";
}
is scalar(grep { $_->{id} eq 'Lk' } @{ $t->ua->get('/v1/bible/books')->res->json->{books} }), 1, 'Luke is there';
# the lectionary counts verses as the Slavonic Bible does; Greek and Brenton sometimes do not
is verses('version=el/bible/spt&book=Jerem&reading=31:31-32&numbering=slavonic'), '38:31 38:32', 'Greek Jeremiah';
is verses('version=el/bible/spt&book=Jerem&reading=31:31-32'), '31:31 31:32', 'its own numbers without numbering';
is verses('version=en/bible/brenton&book=Jerem&reading=31:35-37&numbering=slavonic'), '38:37 38:35 38:36', 'another order';
is verses('version=el/bible/spt&book=Ex&reading=40:5, 9, 10b, 16&numbering=slavonic'), '40:5 40:7 40:9 40:14', 'a part that is a verse there';
is verses('version=el/bible/spt&book=Mica&reading=5:1-2&numbering=slavonic'), '4:14 5:1', 'another chapter';
is verses('version=el/bible/spt&book=Prov&reading=13:25-14:2&numbering=slavonic'), '13:24 13:25 14:1 14:2', 'across chapters';
is verses('version=cu/bible/elis&book=Jerem&reading=31:31&numbering=slavonic'), '31:31', 'Slavonic itself';
is verses('version=el/bible/spt&book=Jerem&reading=31&numbering=slavonic'), verses('version=el/bible/spt&book=Jerem&reading=31'), 'whole chapters are never moved';
{
	my $q = '/v1/bible/passage?version=en/bible/brenton&numbering=slavonic&book=';
	$t->get_ok($q . 'Prov&reading=31:8-32')->json_is('/own_reading' => '26:8-9, 31:10-24, 26, 25, 27-31')
	  ->json_like('/verses/2/text' => qr/virtuous woman/)->json_is('/reading' => '31:8-32')->json_is('/numbering' => 'slavonic');
	$t->get_ok($q . 'Dan&reading=3:1-88')->json_like('/verses/87/text' => qr/Ananias/)->json_hasnt('/verses/88');
	$t->get_ok($q . 'Gen&reading=1:1-3')->json_hasnt('/own_reading');
	$t->get_ok('/v1/bible/passage?book=Gen&reading=1:1&numbering=x')->status_is(400)->json_is('/code' => 'bad_numbering');
	$t->get_ok('/v1/bible/passage?version=el/bible/spt&book=Ex&reading=40:11&numbering=slavonic')->status_is(404)->json_is('/code' => 'no_verses');
}
done_testing;
