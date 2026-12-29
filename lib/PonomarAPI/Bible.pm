package PonomarAPI::Bible;

# Scripture for the JSON API: versions and books from xml/bible.xml, verses from the .text files.
# Paths are only ever built from identifiers found in bible.xml, never from the request.

use strict;
use warnings;
use utf8;
use Encode ();
use XML::Parser;
use PonomarAPI::Numbering;

use constant MAX_CHAPTERS => 20;    # per request

# Old bible.cgi language codes => version. (Its rule was "the first version in that language",
# with Russian falling on the Elizabethan Bible.)
my %DEFAULT = (
	'en' => 'en/bible/kjv',  'ru' => 'cu/bible/elis', 'cu' => 'cu/bible/elis', 'fr' => 'fr/bible/ls',
	'el' => 'el/bible/spt',  'la' => 'la/bible/vulgate', 'ar' => 'ar/bible/svd',
	'zh-Hans' => 'zh/Hans/bible/cuv', 'zh-Hant' => 'zh/Hant/bible/cuv',
);

sub new {
	my ($class, $base) = @_;
	return bless { base => $base, stamp => '' }, $class;
}

sub fail { die { status => $_[0], code => $_[1], detail => $_[2] } }

sub language_tag {
	my $dir = shift;
	return 'ru' if $dir eq 'cu/ru';
	(my $tag = $dir) =~ s{/}{-}g;
	return $tag;
}

## the catalog of versions, reread when bible.xml changes
sub catalog {
	my $self = shift;
	my $file = "$self->{base}xml/bible.xml";
	my $stamp = join ':', (stat $file)[7, 9];
	return $self->{catalog} if $stamp eq $self->{stamp};

	my (@list, %by, $v);
	XML::Parser->new(Handlers => { Start => sub {
		my (undef, $el, %a) = @_;
		if ($el eq 'BIBLE') {
			(my $dir = $a{Id}) =~ s{/bible/.*}{};
			$v = { id => $a{Id}, name => $a{Name}, language => language_tag($dir), direction => 'ltr', books => [], book => {} };
			push @list, $v;
			$by{ $a{Id} } = $v;
		} elsif ($el eq 'INFO' && $v) {
			$v->{direction} = 'rtl' if ($a{Orient} // '') eq 'rtl';
		} elsif ($el eq 'BOOK' && $v && $a{Id} =~ /^\w+$/) {
			my $bk = { id => $a{Id}, name => $a{Name}, short => $a{Short} };
			push @{ $v->{books} }, $bk;
			$v->{book}{ $a{Id} } = $bk;
		}
	} })->parsefile($file);

	$self->{index} = {};
	$self->{stamp} = $stamp;
	return $self->{catalog} = { list => \@list, by => \%by };
}

## the identifiers of books, of all versions together
sub book_ids {
	my %ids = map { map { $_->{id} => 1 } @{ $_->{books} } } @{ $_[0]->catalog->{list} };
	return sort keys %ids;
}

sub versions {
	my $self = shift;
	return [ map { _version($_) } @{ $self->catalog->{list} } ];
}

sub _version { my $v = shift; return { map { $_ => $v->{$_} } qw(id name language direction) } }

## version by id, or the default one for a language
sub version {
	my ($self, $id, $lang) = @_;
	if (defined $id && length $id) {
		return $self->catalog->{by}{$id} || fail(404, 'unknown_version', 'No such version; see /v1/bible/versions.');
	}
	$lang = 'en' unless defined $lang && length $lang;
	my $default = $DEFAULT{$lang} or fail(404, 'unknown_language', 'No Scripture in that language; see /v1/bible/versions.');
	return $self->catalog->{by}{$default} || fail(404, 'unknown_version', 'The default version is not in the data.');
}

## The chapters actually present in the text of a book. bible.xml promises some that are not there.
sub chapters {
	my ($self, $v, $bk) = @_;
	my $file = "$self->{base}$v->{id}/$bk->{id}.text";
	my $stamp = join ':', map { $_ // '' } (stat $file)[7, 9];
	my $hit = $self->{index}{$file};
	return $hit->[1] if $hit && $hit->[0] eq $stamp;
	my (%seen, @ch);
	if (open my $fh, '<:raw', $file) {
		my $c;
		while (my $line = <$fh>) {    # not $_, which callers alias to the catalog
			if ($line =~ /^(?:\xef\xbb\xbf)?#\s*(\d+)/) { $c = 0 + $1 }
			elsif ($c && $line =~ /\|/ && !$seen{$c}++) { push @ch, $c }    # some files have headings and no verses
		}
		close $fh;
	}
	@ch = sort { $a <=> $b } @ch;
	$self->{index}{$file} = [ $stamp, \@ch ];
	return \@ch;
}

sub books {
	my ($self, $id, $lang) = @_;
	my $v = $self->version($id, $lang);
	my @books = map {
		my $ch = $self->chapters($v, $_);
		{ id => $_->{id}, name => $_->{name}, short => $_->{short}, chapters => [ @$ch ] }
	} @{ $v->{books} };
	return { version => _version($v), books => [ grep { @{ $_->{chapters} } } @books ] };
}

## "6:17-23a", "2:11-3:2, 5, 13-14", "4", "5-6" => list of [chapter, verse, part, chapter, verse, part]
## verse 0 .. 9**9 stands for the whole chapter
sub parse_reference {
	my $ref = shift;
	fail(400, 'bad_reading', 'The reading is missing or too long.') unless defined $ref && $ref =~ /\S/ && length $ref <= 200;
	$ref =~ s/[\x{2010}-\x{2015}\x{2212}]/-/g;
	$ref =~ s/\s+//g;
	my $bad = sub { fail(400, 'bad_reading', 'Expected something like 5, 6:17-23 or 2:11-3:2, 5, 13-14.') };
	my $whole = $ref !~ /:/;
	my ($chapter, @out);
	for my $piece (split /[,;]/, $ref, -1) {
		my ($from, $to, $extra) = split /-/, $piece, -1;
		$bad->() if defined $extra;
		$to = $from unless defined $to;
		my @ends;
		for ($from, $to) {
			/^(?:(\d{1,3}):)?(\d{1,3})([a-z]?)$/ or $bad->();
			my ($c, $n, $part) = ($1, $2, $3);
			if ($whole) {
				$bad->() if $part;
				push @ends, [ 0 + $n, @ends ? 9**9 : 0, '' ];
			} else {
				$chapter = $c if defined $c;
				$bad->() unless defined $chapter;
				push @ends, [ 0 + $chapter, 0 + $n, $part ];
			}
		}
		my ($lo, $hi) = @ends;
		$bad->() if $hi->[0] < $lo->[0] || ($hi->[0] == $lo->[0] && $hi->[1] < $lo->[1]);
		push @out, [ @$lo, @$hi ];
	}
	my $span = 0;
	$span += $_->[3] - $_->[0] + 1 for @out;
	fail(400, 'too_long', 'At most ' . MAX_CHAPTERS . ' chapters at a time.') if $span > MAX_CHAPTERS;
	return \@out;
}

## Markup of the .text files => list of runs: "plain", {italic}, {rubric}
sub _runs {
	my $s = shift;
	my %ent = (nbsp => ' ', ndash => '–', quot => '"', amp => '&', lt => '<', gt => '>');
	$s =~ s/<br\s*\/?>/ /gi;
	my @out;
	my $add = sub {
		my ($type, $t) = @_;
		$t =~ s/&#(\d+);/chr $1/ge;
		$t =~ s/&(\w+);/$ent{$1} \/\/ "&$1;"/ge;
		$t =~ s/\s+/ /g;
		return if $t eq '';
		push @out, $type eq 'text' ? $t : { $type => $t =~ s/^ | $//gr };
	};
	while ($s =~ /\G(?:
			\*\*([^*]+)\*{1,2}      # **rubric**; a few lack the second closing asterisk
		|	\*(\([^*]*\))\*         # *(End for Monday)*
		|	<i>(.*?)<\/i>
		|	((?:(?!\*\*[^*]+\*|\*\([^*]*\)\*|<i>.*?<\/i>).)+)
	)/gcsx) {
		if    (defined $1) { $add->('rubric', $1) }
		elsif (defined $2) { $add->('rubric', $2) }
		elsif (defined $3) { $add->('italic', $3) }
		else               { $add->('text',   $4) }
	}
	return @out;
}

## The part of a line before the pipe: verse number(s), with the oddities found in the data
sub _label {
	my $label = shift;
	$label =~ s/subType="[^"]*"//;
	$label =~ s/^l(\d)/1$1/;        # "l2" typed for "12"
	$label =~ s/(\d)З/${1}3/;       # Cyrillic З typed for 3
	my @n = $label =~ /(\d+)/g;
	return map { 0 + $_ } @n;
}

sub passage {
	my ($self, $id, $lang, $book, $reading, $numbering) = @_;
	my $v = $self->version($id, $lang);
	$book = 'Gen' unless defined $book && length $book;
	$book =~ s/ /_/g;
	my $bk = $v->{book}{$book} or fail(404, 'unknown_book', 'That version has no such book; see /v1/bible/books.');
	$reading = '1' unless defined $reading && length $reading;
	fail(400, 'bad_numbering', 'numbering can only be slavonic, or absent for the numbers of the version itself.')
		if defined $numbering && $numbering !~ /^(?:slavonic)?$/;
	my $ranges = parse_reference($reading);
	my $moved;
	($ranges, $moved) = PonomarAPI::Numbering::convert($v->{id}, $bk->{id}, $ranges) if $numbering;
	fail(404, 'no_verses', 'That version does not have those verses.') unless @$ranges;
	my $chapters = $self->chapters($v, $bk);
	fail(404, 'no_text', 'The text of that book is not available in that version.') unless @$chapters;

	my @lines;
	open my $fh, '<:raw', "$self->{base}$v->{id}/$bk->{id}.text" or die "cannot read $v->{id}/$bk->{id}: $!";
	my ($chapter, $last, $aside, $set) = (0, 0, 0, 1);    # set: goes up when verse numbers start over
	while (my $line = <$fh>) {
		utf8::decode($line) or do { $line = Encode::decode('UTF-8', $line) };
		$line =~ s/^\x{feff}//;
		$line =~ s/[\r\n]+$//;
		if ($line =~ /^#\s*(\d+)/) { ($chapter, $last, $aside, $set) = (0 + $1, 0, 0, 1); next }
		if ($line =~ /^==/) { $aside = 1; next }    # notes and additions of the edition follow
		next unless $chapter;
		my ($text, @n);
		if ($line =~ /^([^|]{0,40})\|(.*)$/) {
			$text = $2;
			@n = _label($1);
			@n = () if $text =~ s/^(\d+\p{L})\}\}/$1/;    # Greek verse 42α
		} else {
			$text = $line;                                   # a continuation or a colophon
		}
		next unless $text =~ /[\p{L}\p{N}]/;
		$set++ if @n && $n[0] < $last;
		($last, $aside) = ($n[-1], 0) if @n;
		push @lines, [ $chapter, $last, \@n, $text, $aside, $set ];
	}
	close $fh;

	my @verses;
	for my $r (@$ranges) {
		my ($c1, $v1, $p1, $c2, $v2, $p2, $only) = @$r;
		for my $l (@lines) {
			my ($c, $at, $n, $text, $extra, $in) = @$l;
			next if $only && $only != $in;
			my $first = @$n ? $n->[0] : $at;
			next if $c < $c1 || $c > $c2;
			next if $c == $c1 && $at < $v1;
			next if $c == $c2 && $first > $v2;
			next if $extra && $v2 < 9**9;                                 # only with the whole chapter
			next if !@$n && $c == $c2 && $at == $v2 && $p2 eq 'a';       # an unnumbered second half
			my @runs = _runs($text);
			$runs[0]  =~ s/^ // if @runs && !ref $runs[0];
			$runs[-1] =~ s/ $// if @runs && !ref $runs[-1];
			@runs = grep { ref || length } @runs;
			my %verse = (chapter => $c, verse => @$n ? $n->[0] : undef);
			$verse{verse_end} = $n->[-1] if @$n > 1;
			$verse{part} = $p1 if $p1 && @$n && $c == $c1 && $n->[0] == $v1;
			$verse{part} = $p2 if $p2 && @$n && $c == $c2 && $n->[-1] == $v2;
			my $plain = join '', map { ref $_ ? $_->{italic} // '' : $_ } @runs;
			$plain =~ s/\s+/ /g;
			$plain =~ s/^ | $//g;
			$verse{text} = $plain;
			$verse{runs} = \@runs if grep { ref } @runs;
			push @verses, \%verse;
		}
	}
	fail(404, 'no_verses', 'There are no such verses in that book.') unless @verses;

	my $here = $ranges->[0][0];
	return {
		version  => _version($v),
		book     => { id => $bk->{id}, name => $bk->{name}, short => $bk->{short} },
		reading  => _tidy($reading),
		($numbering ? (numbering => $numbering) : ()),
		($moved ? (own_reading => PonomarAPI::Numbering::text($ranges)) : ()),
		chapter  => $here,
		previous => $self->_neighbor($v, $bk, $here, -1),
		next     => $self->_neighbor($v, $bk, $here, 1),
		verses   => \@verses,
	};
}

sub _tidy {
	my $r = shift;
	$r =~ s/[\x{2010}-\x{2015}\x{2212}]/-/g;
	$r =~ s/\s+//g;
	$r =~ s/[,;]/, /g;
	return $r;
}

## the chapter before or after, crossing into the next book that has text
sub _neighbor {
	my ($self, $v, $bk, $chapter, $step) = @_;
	my @c = @{ $self->chapters($v, $bk) };
	@c = reverse @c if $step < 0;
	for (@c) { return { book => $bk->{id}, chapter => $_ } if ($_ - $chapter) * $step > 0 }
	my @books = @{ $v->{books} };
	@books = reverse @books if $step < 0;
	while (my $passed = shift @books) { last if $passed->{id} eq $bk->{id} }
	for my $next (@books) {
		my $ch = $self->chapters($v, $next);
		return { book => $next->{id}, chapter => $step > 0 ? $ch->[0] : $ch->[-1] } if @$ch;
	}
	return undef;
}

1;
