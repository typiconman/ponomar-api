# Ponomar API

The calendar of the Orthodox Church as JSON, for any day from AD 34 to 99999: feasts and saints, fasts,
Scripture readings, lives and icons of the saints, the Bible in several versions, and the Paschalion.
English, Russian, French, Greek and Chinese.

It runs at **https://api.ponomar.net/**, free to use from any website, without a key. The guide is there, in
[English](https://api.ponomar.net/) and [Russian](https://api.ponomar.net/ru).

    curl "https://api.ponomar.net/v1/day/today?tz=Europe/Moscow&lang=en"

To show the calendar on a website, no programming is needed: the guide explains `calendar.js`.
You need this repository only to run your own copy or to change the code.

It replaces [perl-ponomar-api](https://github.com/typiconman/perl-ponomar-api). Its modules
are now the internal engine of the API (see below).

## Run it

    sudo apt install libmojolicious-perl libxml-parser-perl libyaml-tiny-perl     # or: cpanm --installdeps .
    git clone https://github.com/typiconman/ponomar.git                          # the data
    export PONOMAR_DATA=$PWD/ponomar/Ponomar/languages
    perl ponomar-api.pl daemon -l http://127.0.0.1:8090
    curl http://127.0.0.1:8090/v1/day/2026-12-25

The data is read from disk, so a `git pull` there takes effect without a restart. For a server, `deploy/` has a
systemd unit and an nginx site. Set `PONOMAR_API_URL` to your own address, so that the links in the answers lead there.
After changing the code: `systemctl reload ponomar-api`.

## The engine

`lib/Ponomar.pm` and `lib/Ponomar/` work out the calendar: they read the XML data and apply the rules for services,
readings, fasts and dates. `lib/PonomarAPI/` turns the results into JSON. The engine comes from perl-ponomar-api, but it
is an internal part of the API now and may change without notice. Programs should use the JSON API, which is stable
within `/v1`.

If you used perl-ponomar-api from Perl, its repository stays readable, but gets no more fixes. The Church Slavonic
numerals (`Ponomar::Cu`) are only there; the API does not need them.

## What is where

| Path | What it is |
|---|---|
| `ponomar-api.pl` | addresses, errors, caching, CORS |
| `lib/PonomarAPI/Day.pm` | a day of the calendar, and a month for a grid; add new data to the hash returned by `day()` |
| `lib/PonomarAPI/Saint.pm` | lives, names and icons of the saints; turns the hand-written HTML of the lives into safe HTML |
| `lib/PonomarAPI/Paschalion.pm` | Pascha, movable feasts, Typicon cycles and astronomical Easter by year; gives the same results as `js/computus.js` on the site, so change both together |
| `lib/PonomarAPI/Bible.pm` | versions, books, passages |
| `lib/PonomarAPI/Numbering.pm` | where the Greek Bible and Brenton number lectionary passages differently (`numbering=slavonic`) |
| `lib/Ponomar.pm`, `lib/Ponomar/` | the engine, from perl-ponomar-api, with the changes below |
| `public/index.html`, `public/ru.html` | the instructions for webmasters and the reference, in English (`/`) and Russian (`/ru`); change both together |
| `public/openapi.json` | the machine-readable description |
| `public/calendar.js` | the calendar that other sites embed with one line; changes reach all of them, so keep its options working |
| `public/typicon.woff2` | the Typicon signs U+1F540 to U+1F543 from the Ponomar font as published in Google Fonts (1.302, SIL OFL 1.1), for `calendar.js`. Served from here because the standard Google Fonts stylesheet leaves these signs out, and so that visitors of other sites are not sent to Google |
| `deploy/` | systemd unit and nginx site |

## Changes to the engine since perl-ponomar-api

- `Saint.pm`: a `<SERVICE>` without `Type` no longer erases the rank read from an earlier file.
- `Saint.pm`, `Service.pm`: fixes for a process that keeps running (a memory cycle, a stuck flag).
- `JDate.pm`: the Gregorian year, month and day are proleptic before October 15, 1582, as documented there; they used to be Julian.
- `Ponomar.pm`: the locale file is loaded in a plain block, not `INIT`.
- `Util.pm`: the data path comes from `PONOMAR_DATA`; `File::ShareDir` is not needed.

## Test

    prove -l t

`xt/lucan-jump.t` compares the readings with those of the old `menologion.cgi` of ponomar.net for all 532 years of the
cycle, which takes most of an hour. It runs the old script itself, which is not in this repository, and is skipped
without it (`PONOMAR_OLD` says where it is). For a part: `perl xt/lucan-jump.t --from 2026 --to 2030 --lang ru`. In
languages other than English, expect differences where the API keeps ranks that the old library lost.

## License

The code is under the Artistic License, as perl-ponomar-api was: see [LICENSE](LICENSE). The data is in
[its own repository](https://github.com/typiconman/ponomar), with its own terms. `public/typicon.woff2` is a part of the
Ponomar font, under the [SIL Open Font License](licenses/OFL.txt). There is NO WARRANTY of any kind.
