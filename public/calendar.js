/* The Ponomar calendar for any website. Instructions: https://api.ponomar.net/

     <script async src="https://api.ponomar.net/calendar.js"></script>

   shows today's calendar where it stands. If the page has elements with data-ponomar="...",
   the script fills those instead: data-ponomar="date saints readings".
   Options, on the script or on an element: data-lang, data-date, data-calendar, data-tz,
   data-year="creation" (adds the year from the Creation of the World to the date).
   No cookies, no tracking. */
(function () {
  "use strict";
  var script = document.currentScript;
  var API = script && script.src ? new URL(script.src).origin : "https://api.ponomar.net";
  var ALL = ["date", "feast", "saints", "fasting", "readings", "credit"];
  var PARTS = ALL.concat("icon");
  var TEXT = {
    en: { old: "{} (Old Style)", am: "year {} from the Creation of the World", readings: "Scripture readings:", credit: "Complete online menologion from Ponomar", life: "Life of the saint",
      ranks: ["", "No mark in the Typicon", "Six stichera", "Doxology", "Polyeleos", "Vigil", "Great feast"] },
    ru: { old: "{} по старому стилю", am: "{} год от сотворения мира", readings: "Чтения дня:", credit: "Полный месяцеслов на сайте «Пономарь»",
      ranks: ["", "Без знака в Типиконе", "Шестеричная служба", "Славословная служба", "Полиелейная служба", "Бденная служба", "Великий праздник"] },
    fr: { old: "{} (ancien style)", am: "an {} depuis la création du monde", readings: "Lectures scripturales :", credit: "Calendrier orthodoxe sur le site Ponomar",
      ranks: ["", "Sans signe dans le Typicon", "Six stichères", "Doxologie", "Polyéléos", "Vigile", "Grande fête"] },
    el: { old: "{} (παλαιὸ ἡμερολόγιο)", am: "ἔτος {} ἀπὸ κτίσεως κόσμου", readings: "Ἀναγνώσματα:", credit: "Ponomar" },
    "zh-Hans": { old: "{}（儒略历）", am: "创世纪元{}年", readings: "读经：", credit: "Ponomar" },
    "zh-Hant": { old: "{}（儒略曆）", am: "創世紀元{}年", readings: "讀經：", credit: "Ponomar" }
  };
  /* the signs of the Typicon, by rank; from 3 up they are red */
  var SIGNS = ["", "✺", "\u{1F543}", "\u{1F543}", "\u{1F542}", "\u{1F541}", "\u{1F540}"];
  var CSS = "@font-face{font-family:'Ponomar Typicon';src:url('" + API + "/typicon.woff2') format('woff2');unicode-range:U+1F540-1F543}" +
    ".ponomar-sign{font-family:'Ponomar Typicon',sans-serif;font-style:normal;font-weight:normal}.ponomar-red{color:#c00}" +
    ".ponomar-part{margin:0 0 .5em}.ponomar-credit{font-size:.85em}.ponomar-icon img{max-width:100%;max-height:250px;height:auto}";
  var days = {};

  function language(tag) {
    var t = String(tag || document.documentElement.lang || "en").toLowerCase();
    if (/^zh/.test(t)) return /hant|tw|hk|mo/.test(t) ? "zh-Hant" : "zh-Hans";
    if (/^cu/.test(t)) return "ru";
    t = t.slice(0, 2);
    return TEXT[t] ? t : "en";
  }

  /* The date where the visitor is, or in the time zone asked for. */
  function today(tz) {
    var p = {};
    new Intl.DateTimeFormat("en-u-ca-gregory-nu-latn", { timeZone: tz || undefined, year: "numeric", month: "2-digit", day: "2-digit" })
      .formatToParts(new Date()).forEach(function (x) { p[x.type] = x.value; });
    return p.year + "-" + p.month + "-" + p.day;
  }

  function load(date, calendar, lang) {
    var url = API + "/v1/day/" + encodeURIComponent(date) + "?lang=" + lang + (calendar ? "&calendar=" + encodeURIComponent(calendar) : "");
    return days[url] = days[url] || fetch(url).then(function (r) {
      return r.json().then(function (j) { if (!r.ok) throw new Error(j.detail); return j; });
    });
  }

  function make(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text) e.textContent = text;
    return e;
  }
  function link(url, text) {
    var a = make("a", "", text);
    a.href = url; a.target = "_blank"; a.rel = "noopener";
    return a;
  }
  function put(box) { for (var i = 1; i < arguments.length; i++) box.append(arguments[i]); }

  /* one commemoration: its sign, and its name in bold if it is important */
  function commemoration(box, c, bold, t) {
    var r = Math.min(c.rank, 6), name = c.life_url ? link(c.life_url) : make("span");
    if (r > 0) {
      var s = make("span", "ponomar-sign" + (r > 2 ? " ponomar-red" : ""), SIGNS[r]);
      if (t.ranks) { s.title = t.ranks[r]; s.setAttribute("role", "img"); s.setAttribute("aria-label", t.ranks[r]); }
      put(box, s, " ");
    }
    if (c.name_html) name.innerHTML = c.name_html; else name.textContent = c.name;   /* name_html is safe: see the API */
    if (bold) { var b = make("b"); b.append(name); name = b; }
    put(box, name);
  }

  var draw = {
    date: function (box, day, t, lang, alone, year) {
      var civil = new Date(day.date.gregorian + "T00:00:00Z");
      put(box, make("b", "", civil.toLocaleDateString(lang, { timeZone: "UTC", weekday: "long", year: "numeric", month: "long", day: "numeric" })),
        " · " + t.old.replace("{}", day.date.display.julian));
      if (year === "creation") put(box, " · " + t.am.replace("{}", day.date.year_am));
    },
    feast: function (box, day, t) {
      day.commemorations.filter(function (c) { return c.cycle === "movable"; }).forEach(function (c, i) {
        if (i) put(box, "; ");
        commemoration(box, c, i === 0, t);
      });
      if (day.tone) put(box, (box.childNodes.length ? "; " : "") + day.tone.name);
    },
    saints: function (box, day, t) {
      day.commemorations.filter(function (c) { return c.cycle === "fixed"; }).forEach(function (c, i) {
        if (i) put(box, "; ");
        commemoration(box, c, c.rank >= 4, t);
      });
    },
    fasting: function (box, day) { if (day.fasting) put(box, day.fasting.name); },
    readings: function (box, day, t, lang, alone) {
      if (!day.readings.length) return;
      if (!alone) put(box, make("b", "", t.readings), " ");
      day.readings.forEach(function (r, i) {
        put(box, i ? "; " : "", link(r.url, r.display), r.pericope ? " (§ " + r.pericope + ")" : "");
      });
    },
    icon: function (box, day) {
      if (!day.icon) return;
      var img = make("img");
      img.src = day.icon; img.alt = ""; put(box, img);
    },
    credit: function (box, day, t) { put(box, link("https://ponomar.net/", t.credit)); }
  };

  function fill(el) {
    var own = el.dataset, common = script ? script.dataset : {};
    function option(name) { return own[name] || common[name] || ""; }
    var lang = language(option("lang")), t = TEXT[lang], parts = [];
    (own.ponomar || "all").split(/[\s,]+/).forEach(function (p) {
      if (p === "all") parts = parts.concat(ALL);
      else if (PARTS.indexOf(p) >= 0) parts.push(p);
      else if (p) console.warn('Ponomar calendar: there is no part "' + p + '"; use ' + PARTS.join(", ") + " or all.");
    });
    return Promise.resolve().then(function () {
      return load(option("date") || today(option("tz")), option("date") ? option("calendar") : "", lang);
    }).then(function (day) {
      var out = document.createDocumentFragment();
      parts.forEach(function (p) {
        var box = parts.length > 1 ? make("div", "ponomar-part ponomar-" + p) : document.createDocumentFragment();
        draw[p](box, day, t, lang, parts.length === 1, option("year"));
        if (box.childNodes.length) out.append(box);
      });
      el.lang = lang;
      el.replaceChildren(out);   /* what was there before stays if anything fails */
    }).catch(function (e) { console.warn("Ponomar calendar: " + e.message); });
  }

  function start() {
    if (!document.getElementById("ponomar-style")) {
      var style = make("style", "", CSS);
      style.id = "ponomar-style";
      document.head.prepend(style);   /* first, so that the page's own styles win */
    }
    var places = Array.from(document.querySelectorAll("[data-ponomar]:not([data-ponomar-done])"));
    if (!places.length && script && document.body.contains(script) && !document.querySelector("[data-ponomar]")) {
      var box = make("div", "ponomar-calendar");
      script.after(box);
      places = [box];
    }
    places.forEach(function (el) { el.setAttribute("data-ponomar-done", ""); fill(el); });
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start); else start();
})();
