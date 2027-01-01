#!/usr/bin/env perl
# The Ponomar JSON API, https://api.ponomar.net/  (see README.md)
#
#   perl ponomar-api.pl daemon -l http://127.0.0.1:8090      to try it
#   hypnotoad ponomar-api.pl                                 on the server, behind nginx
#
# Read-only, no cookies, no database. Every answer comes from the data repository on disk, so a
# "git pull" there is picked up without a restart.

use Mojolicious::Lite -signatures;
use Mojo::File qw(curfile);
use Mojo::JSON qw(encode_json);
use Mojo::Util qw(sha1_sum);
use lib curfile->dirname->child('lib')->to_string;
use PonomarAPI::Day;
use PonomarAPI::Bible;
use PonomarAPI::Saint;
use PonomarAPI::Paschalion;

my $data  = $Ponomar::Util::basepath;
my $bible = PonomarAPI::Bible->new($data);
die "PONOMAR_DATA: no xml/bible.xml under $data\n" unless -f "${data}xml/bible.xml";
my $public_url = ($ENV{PONOMAR_API_URL} || 'https://api.ponomar.net') =~ s{/+$}{}r;

app->mode($ENV{MOJO_MODE} || 'production');
app->log->path($ENV{PONOMAR_API_LOG}) if $ENV{PONOMAR_API_LOG};    # hypnotoad closes STDERR
app->log->level('warn') unless $ENV{MOJO_LOG_LEVEL};
app->secrets(['no sessions are used']);
app->renderer->compress(1);
app->config(hypnotoad => {
	listen   => [ $ENV{PONOMAR_API_LISTEN} || 'http://127.0.0.1:8090' ],
	workers  => 3,
	clients  => 1,       # the work is computation, so one request at a time per worker
	accepts  => 2000,    # replace a worker now and then
	proxy    => 1,
	pid_file => $ENV{PONOMAR_API_PID} || '/tmp/ponomar-api.pid',
});

# The data is public and the API uses no cookies, so any site may read it. nginx must not add this header again.
hook after_dispatch => sub ($c) {
	my $h = $c->res->headers;
	$h->access_control_allow_origin('*');
	$h->header('X-Content-Type-Options' => 'nosniff');
	# Search engines may load the data (the pages on ponomar.net need it) but should not list raw JSON.
	$h->header('X-Robots-Tag' => 'noindex') if ($h->content_type // '') =~ /json/;
	$h->remove('Server');
};

helper problem => sub ($c, $status, $code, $detail) {
	$c->res->headers->cache_control('no-store');
	$c->res->headers->content_type('application/problem+json');
	$c->render(status => $status, data => encode_json({ type => 'about:blank', status => $status, code => $code, detail => $detail }));
};

# Run $make; send its result as JSON with an ETag, or a problem document if it dies.
helper answer => sub ($c, $max_age, $make) {
	my $result = eval { $make->() };
	if (my $e = $@) {
		return $c->problem(@$e{qw(status code detail)}) if ref $e eq 'HASH';
		$c->app->log->error("$e");    # may name files on the server: not for the client
		return $c->problem(500, 'internal', 'Something went wrong on the server.');
	}
	my $body = encode_json($result);
	$c->res->headers->cache_control("public, max-age=$max_age");
	return $c->rendered(304) if $c->is_fresh(etag => sha1_sum($body));
	$c->res->headers->content_type('application/json; charset=utf-8');
	$c->render(data => $body);
};

get '/v1/day/:date' => [ date => qr/[^\/]+/ ] => sub ($c) {
	my $today = $c->param('date') eq 'today';
	$c->answer($today ? 300 : 3600, sub {
		my $lang = PonomarAPI::Day::language($c->param('lang'));
		my $jdn = $today ? PonomarAPI::Day::today($c->param('tz')) : PonomarAPI::Day::parse_date($c->param('date'), $c->param('calendar'));
		return PonomarAPI::Day::day($jdn, $lang, "$public_url/v1");
	});
};

get '/v1/month/:month' => [ month => qr/[^\/]+/ ] => sub ($c) {
	$c->answer(3600, sub {
		return PonomarAPI::Day::month($c->param('month'), $c->param('calendar'), PonomarAPI::Day::language($c->param('lang')));
	});
};

get '/v1/saints/:id' => [ id => qr/\d{1,12}/a ] => sub ($c) {
	$c->answer(3600, sub {
		return PonomarAPI::Saint::saint($c->param('id'), PonomarAPI::Day::language($c->param('lang')), "$public_url/v1");
	});
};

get '/v1/paschalion' => sub ($c) {
	$c->answer(86400, sub { return PonomarAPI::Paschalion::years($c->param('start'), $c->param('stop')) });
};

get '/v1/bible/versions' => sub ($c) {
	$c->answer(3600, sub { return { versions => $bible->versions } });
};

get '/v1/bible/books' => sub ($c) {
	$c->answer(3600, sub { return $bible->books($c->param('version'), bible_language($c)) });
};

get '/v1/bible/passage' => sub ($c) {
	$c->answer(3600, sub {
		return $bible->passage($c->param('version'), bible_language($c), $c->param('book'), $c->param('reading'), $c->param('numbering'));
	});
};

sub bible_language ($c) {
	my $l = $c->param('lang') // return undef;
	return $l eq 'cu/ru' ? 'ru' : $l =~ s{/}{-}gr;
}

get '/v1/icons/:dir/:cid/:file' => [ dir => [qw(cu el zh en fr)], cid => qr/\d+/, file => qr/\d+\.jpg/ ] => sub ($c) {
	my $file = Mojo::File->new($data, $c->param('dir'), 'icons', $c->param('cid'), $c->param('file'));
	return $c->problem(404, 'no_icon', 'There is no such icon.') unless -f $file;
	$c->res->headers->cache_control('public, max-age=86400');
	$c->reply->file($file);
};

get '/' => sub ($c) { $c->reply->static('index.html') };
get '/ru' => sub ($c) { $c->reply->static('ru.html') };

# CORS preflight, which a plain GET does not need but some libraries send
options '/*any' => { any => '' } => sub ($c) {
	my $h = $c->res->headers;
	$h->header('Access-Control-Allow-Methods' => 'GET, HEAD, OPTIONS');
	$h->header('Access-Control-Allow-Headers' => 'Content-Type, If-None-Match');
	$h->header('Access-Control-Max-Age' => 86400);
	$c->rendered(204);
};

any '/*any' => { any => '' } => sub ($c) {
	return $c->problem(405, 'read_only', 'This API is read-only.') unless $c->req->method =~ /^(?:GET|HEAD)$/;
	$c->problem(404, 'not_found', 'No such address; see https://api.ponomar.net/ for the list.');
};

app->start;
