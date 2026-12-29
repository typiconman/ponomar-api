package PonomarAPI::Saint;

# One saint or feast: names, lives and icons. Replaces cgi-bin/lives.cgi.
# The lives are read here and not by Ponomar::Saint, which keeps only the last <LIFE> of a file
# and loses the <br/> and <p> inside it.

use strict;
use warnings;
use utf8;
use XML::Parser;
use Ponomar::JDate;
use Ponomar::Saint;
use Ponomar::Util;
use PonomarAPI::Day;

# In which directories a life may be, by language. The monotonic Greek directory, el/mono, has some
# 3,900 more lives, taken from saint.gr: to offer them, write ['el', 'el/mono'].
our %LIFE_DIRS = (en => ['en'], ru => [ 'cu/ru', 'cu' ], fr => ['fr'], el => ['el'], 'zh-Hans' => ['zh/Hans'], 'zh-Hant' => ['zh/Hant']);
my @LANGS = ('en', 'ru', 'fr', 'el', 'zh-Hans', 'zh-Hant');

## the languages that have a life of this saint
sub life_languages {
	my $cid = shift;
	my @found;
	LANG: for my $lang (@LANGS) {
		for my $dir (@{ $LIFE_DIRS{$lang} }) {
			open my $fh, '<:raw', "$Ponomar::Util::basepath$dir/xml/lives/$cid.xml" or next;
			my $xml = do { local $/; <$fh> };
			while ($xml =~ m{<LIFE\b[^>]*(?<!/)>(.*?)</LIFE>}gs) {
				if ($1 =~ /\S/) { push @found, $lang; next LANG }
			}
		}
	}
	return @found;
}

sub _lives {
	my ($cid, $lang) = @_;
	for my $dir (@{ $LIFE_DIRS{$lang} }) {
		my $file = "$Ponomar::Util::basepath$dir/xml/lives/$cid.xml";
		next unless -f $file;
		my (@lives, $life);
		XML::Parser->new(Handlers => {
			Start => sub {
				my (undef, $e, %a) = @_;
				if ($e eq 'LIFE') { $life = { attr => \%a, text => '' } }
				elsif ($life) { $life->{text} .= '<' . lc($e) . '>' }
			},
			End => sub {
				my (undef, $e) = @_;
				if ($e eq 'LIFE') { push @lives, $life if $life && $life->{text} =~ /\S/; undef $life }
				elsif ($life && lc $e ne 'br') { $life->{text} .= '</' . lc($e) . '>' }
			},
			Char => sub { $life->{text} .= $_[1] if $life },
		})->parsefile($file);
		return map {
			my $a = $_->{attr};
			(my $source = $a->{Copyright} // '') =~ s/^\s+|\s+$//g;
			{
				html => html($_->{text}, $lang),
				length $source ? (source => $source) : (),
				length($a->{Translator} // '') ? (translator => $a->{Translator}) : (),
			}
		} @lives if @lives;
	}
	return;
}

# ── markup ──────────────────────────────────────────────────────────────

sub _text {
	my $s = shift;
	$s =~ s/&(?!(?:#\d+|#x[0-9a-fA-F]+|[a-zA-Z]+\d*);)/&amp;/g;
	$s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g;
	return $s;
}

my %INLINE = map { $_ => 1 } qw(a b i em strong sup);
my %BLOCK = map { $_ => 1 } qw(p h3 ul ol li);
my %BOOK = (sirachs => 'Sirach', mat => 'Mt', isiah => 'Isa', isaiah => 'Isa', phil => 'Philip');    # slips in the lives
my %books;

## where a link inside a life leads: bible=Jn#14:23, comm=487 or an ordinary address
sub _href {
	my ($to, $lang) = @_;
	if ($to =~ /^\W*(?:bib\w*=)?([A-Za-z_]+)#(\d[\d:,;. \-–]*[a-z]?)$/) {
		my ($book, $reading) = (lc $1, $2);
		%books = map { lc $_ => $_ } PonomarAPI::Bible->new($Ponomar::Util::basepath)->book_ids unless %books;
		$book = $books{ lc($BOOK{$book} // $book) } or return;
		$reading =~ tr/–;/-,/;
		return PonomarAPI::Day::bible_url($lang, $book, $reading);
	}
	return PonomarAPI::Day::life_url($1, $lang) if $to =~ /^(?:comm|com|commemoration|saint)=(\d+)a?$/;
	return $to if $to =~ m{^https?://[^\s"'<>]+$};
	return;
}

## The text of a life has hand-written HTML, not always well formed. The result has only the tags
## named above, balanced, without attributes except href: it is safe to insert in a page.
sub html {
	my ($in, $lang) = @_;
	my ($out, @open) = ('');
	my $close = sub {    # close everything up to and including the innermost of these
		my %which = map { $_ => 1 } @_;
		return unless grep { $which{$_} } @open;
		while (@open) { my $e = pop @open; $out .= "</$e>"; last if $which{$e} }
	};
	my $paragraph = sub { unless (grep { $BLOCK{$_} && $_ ne 'ul' && $_ ne 'ol' } @open) { $out .= '<p>'; push @open, 'p' } };
	for my $piece (split /(<\/?[a-zA-Z][a-zA-Z0-9]*(?:[\s\/][^<>]*)?>)/, $in) {
		if ($piece =~ /^<(\/?)([a-zA-Z][a-zA-Z0-9]*)([^<>]*)>$/) {
			my ($end, $tag, $rest) = ($1, lc $2, $3);
			if ($tag eq 'br') { $out .= '<br>' if grep { $_ eq 'p' || $_ eq 'li' } @open }
			elsif ($BLOCK{$tag}) {
				if ($end) { $close->($tag) }
				else {
					$close->('p', 'h3');
					$close->('li') if $tag eq 'li';
					$out .= "<$tag>"; push @open, $tag;
				}
			}
			elsif ($INLINE{$tag}) {
				if ($end) { $close->($tag) if grep { $_ eq $tag } @open }
				else {
					my $attr = '';
					if ($tag eq 'a') {
						my ($to) = $rest =~ /href\s*=\s*["'“”«»\s]*([^"'“”«»>]*)/i;
						my $href = defined $to ? _href($to =~ s/\s+$//r, $lang) : undef;
						next unless defined $href;    # the words stay, without a link
						$close->('a');
						$attr = ' href="' . _text($href) . '"';
					}
					$paragraph->();
					$out .= "<$tag$attr>"; push @open, $tag;
				}
			}
			next;
		}
		my @parts = split /\n[ \t]*\n\s*/, $piece;
		for my $i (0 .. $#parts) {
			$close->('p') if $i;
			next unless $parts[$i] =~ /\S/ || @open;
			$paragraph->() if $parts[$i] =~ /\S/;
			$out .= _text($parts[$i]);
		}
	}
	$out .= "</$_>" for reverse @open;
	1 while $out =~ s{<(p|h3|li)>\s*</\1>}{}g;
	return $out;
}

# ── the answer ──────────────────────────────────────────────────────────

sub saint {
	my ($cid, $lang, $url) = @_;
	my $dir = $PonomarAPI::Day::LANG{$lang};
	my $base = $Ponomar::Util::basepath;
	my @names = ($lang, grep { $_ ne $lang } @LANGS);
	grep { -f "$base$_/xml/lives/$cid.xml" } '.', 'cu', values %PonomarAPI::Day::LANG
		or PonomarAPI::Day::fail(404, 'no_saint', 'There is no saint or feast with this number.');

	# some names depend on the day; here there is none, so take what holds today, or else any
	my ($y, $m, $d) = PonomarAPI::Day::_from_jdn('julian', PonomarAPI::Day::today());
	my ($name, $name_lang);
	for my $l (@names) {
		my $dir = $PonomarAPI::Day::LANG{$l};
		next unless -f "$base$dir/xml/lives/$cid.xml" || $l eq 'ru' && -f "${base}cu/xml/lives/$cid.xml";
		my $n = Ponomar::Saint->new(CId => $cid, Src => 'nameonly', Date => Ponomar::JDate->new($m, $d, $y), Lang => $dir, GS => 1)->getKey('Name');
		$name = $n && $n->{Nominative} || _any_name($cid, $l) || $n && $n->{Short} or next;
		$name_lang = $l;
		last;
	}
	my @icons = PonomarAPI::Day::icons($base, $cid, $url);
	return {
		id => "$cid",
		language => $lang,
		defined $name ? (PonomarAPI::Day::name_fields('name', $name), name_language => $name_lang) : (name => undef),
		page_url => PonomarAPI::Day::life_url($cid, $lang),
		lives => [ _lives($cid, $lang) ],
		life_languages => [ life_languages($cid) ],
		icons => \@icons,
	};
}

sub _any_name {
	my ($cid, $lang) = @_;
	my $name;
	for my $dir (reverse 'cu' x ($lang eq 'ru'), $PonomarAPI::Day::LANG{$lang}) {
		next unless length $dir && -f "$Ponomar::Util::basepath$dir/xml/lives/$cid.xml";
		XML::Parser->new(Handlers => { Start => sub { my (undef, $e, %a) = @_; $name ||= $a{Nominative} if $e eq 'NAME' } })
			->parsefile("$Ponomar::Util::basepath$dir/xml/lives/$cid.xml");
	}
	return $name;
}

1;
