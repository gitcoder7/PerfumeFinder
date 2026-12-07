import WebKit

// Hidden browser that loads Fragrantica pages and reads data off them.
// It keeps its cookies, so once you sign in (globe button) you stay signed in.
@MainActor
final class Fetcher {
    let webView = WKWebView()
    var isBlocked: @MainActor () -> Bool = { false }   // true while you use the browser yourself
    private var busy = false

    // Only one job may use the browser at a time
    private func exclusive<T>(_ work: () async -> T?) async -> T? {
        while busy || isBlocked() {
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(250))
        }
        busy = true
        defer { busy = false }
        return await work()
    }

    // Runs JavaScript on the page once per second until it returns usable data
    private func poll<T: Decodable>(_ js: String, _ args: [String: Any], tries: Int = 20,
                                    keepLast: Bool = false,
                                    until done: (T) -> Bool) async -> T? {
        var last: T?
        for _ in 0..<tries {
            if Task.isCancelled { return nil }
            if let json = try? await webView.callAsyncJavaScript(
                    js, arguments: args, contentWorld: .page) as? String,
               let value = try? JSONDecoder().decode(T.self, from: Data(json.utf8)) {
                last = value
                if done(value) { return value }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return keepLast ? last : nil
    }

    private func open(_ url: String) -> Bool {
        guard let u = URL(string: url) else { return false }
        webView.load(URLRequest(url: u))
        return true
    }

    // MARK: Search and perfume pages

    func search(_ query: String) async -> [SearchResult] {
        await exclusive { () async -> [SearchResult]? in
            var c = URLComponents(string: "https://www.fragrantica.com/search/")!
            c.queryItems = [URLQueryItem(name: "query", value: query)]
            webView.load(URLRequest(url: c.url!))
            return await poll(Self.searchJS, ["q": query.lowercased()]) {
                (r: [SearchResult]) in !r.isEmpty
            }
        } ?? []
    }

    func details(_ url: String) async -> PerfumeDetails? {
        guard let u = URL(string: url) else { return nil }
        return await exclusive { () async -> PerfumeDetails? in
            webView.load(URLRequest(url: u))
            return await poll(Self.detailsJS, ["must": u.lastPathComponent]) {
                (d: PerfumeDetails) in d.hasNotes
            }
        }
    }

    // MARK: Your account

    func wardrobe(user: String) async -> [Shelf]? {
        await exclusive { () async -> [Shelf]? in
            _ = open("https://www.fragrantica.com/@\(user)#wardrobe")
            var last = -1, stable = 0
            return await poll(Self.wardrobeJS, [:], tries: 25) { (s: [Shelf]) in
                let count = s.reduce(0) { $0 + $1.items.count }
                stable = count == last ? stable + 1 : 0
                last = count
                return count > 0 && stable >= 2
            }
        }
    }

    func notes(user: String) async -> [MyNote]? {
        await exclusive { () async -> [MyNote]? in
            _ = open("https://www.fragrantica.com/@\(user)#notes")
            var last = -1, stable = 0
            let page = await poll(Self.notesJS, [:], tries: 30, keepLast: true) { (p: NotesPage) in
                stable = p.notes.count == last ? stable + 1 : 0
                last = p.notes.count
                return !p.notes.isEmpty && (p.done || stable >= 4)
            }
            guard let page, !page.notes.isEmpty else { return nil }
            return page.notes
        }
    }

    // Opens the perfume page, clicks "Add Note"/"Edit my note", types the text and presses Save
    func saveNote(url: String, text: String) async -> Bool {
        guard let u = URL(string: url) else { return false }
        return await exclusive { () async -> Bool? in
            webView.load(URLRequest(url: u))
            let args: [String: Any] = ["must": u.lastPathComponent, "text": text]
            guard await poll(Self.saveNoteJS, args, tries: 25, until: {
                (s: Stage) in s.stage == "saved"
            }) != nil else { return false }
            // The dialog closing means Fragrantica accepted it
            let closed = await poll(Self.dialogJS, [:], tries: 10) { (s: Stage) in s.stage == "closed" }
            return closed != nil
        } ?? false
    }

    // MARK: JavaScript

    static let searchJS = """
    if (!location.pathname.startsWith('/search')) return 'null';
    const shown = (new URLSearchParams(location.search).get('query') || '').toLowerCase().trim();
    if (shown && shown !== q.trim()) return 'null';
    const words = q.split(/\\s+/).filter(w => w.length > 2);
    const seen = new Set(), out = [];
    for (const a of document.querySelectorAll('a[href*="/perfume/"]')) {
      const url = a.href.split('#')[0];
      const name = a.innerText.replace(/\\s+/g, ' ').trim();
      if (!/-\\d+\\.html$/.test(url) || !name || seen.has(url)) continue;
      const lower = name.toLowerCase();
      if (words.length && !words.some(w => lower.includes(w))) continue;
      seen.add(url); out.push({ name, url });
    }
    return JSON.stringify(out.slice(0, 30));
    """

    static let detailsJS = """
    if (!location.href.includes(must)) return 'null';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const noteNames = root => [...new Set(
      [...root.querySelectorAll('a[href*="/notes/"]')]
        .map(a => clean(a.innerText) || clean(a.querySelector('img')?.alt)
                  || clean(a.parentElement.innerText))
        .filter(Boolean))];
    const section = label => {
      const h = [...document.querySelectorAll('h4')]
        .find(e => clean(e.innerText).toLowerCase() === label);
      return h?.nextElementSibling ? noteNames(h.nextElementSibling) : [];
    };
    const top = section('top notes'), middle = section('middle notes'),
          base = section('base notes');
    const other = (top.length + middle.length + base.length) ? []
      : noteNames(document.querySelector('#pyramid') || document.body);
    const meta = p => document.querySelector(`meta[property="${p}"]`)?.content || '';
    const accords = (() => {
      const head = [...document.querySelectorAll('body *')].find(e =>
        e.childElementCount === 0 && clean(e.textContent).toLowerCase() === 'main accords');
      let box = head?.parentElement;
      for (let i = 0; i < 5 && box; i++, box = box.parentElement) {
        const bars = [...box.querySelectorAll('[style*="width"]')]
          .filter(b => /width:\\s*[\\d.]+%/.test(b.getAttribute('style')) && clean(b.textContent));
        if (bars.length >= 2) return bars.slice(0, 10).map(b => ({
          name: clean(b.textContent),
          weight: parseFloat(b.getAttribute('style').match(/width:\\s*([\\d.]+)%/)[1]) }));
      }
      return [];
    })();
    const id = (location.pathname.match(/-(\\d+)\\.html$/) || [])[1] || '';
    const pics = [...document.querySelectorAll('img')]
      .map(i => i.currentSrc || i.src || '')
      .filter(s => /mdimg\\/perfume/.test(s) && id && s.includes('.' + id + '.'));
    const bottle = pics.find(s => s.includes('375x500')) || pics[0]
      || (id ? `https://fimgs.net/mdimg/perfume/375x500.${id}.jpg` : '');
    return JSON.stringify({
      name: clean(document.querySelector('h1')?.innerText) || meta('og:title'),
      image: bottle || meta('og:image'), fallbackImage: meta('og:image'),
      accords, top, middle, base, other
    });
    """

    // Finds shelf headers like "Perfumes I Have 9 + Add" and the bottles under each
    static let wardrobeJS = """
    if (!location.pathname.startsWith('/@')) return 'null';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const isPerfume = h => /\\/perfume\\/.+-\\d+\\.html/.test(h || '');
    const headRe = /^(.{1,50}?) (\\d+) \\+? ?Add$/;
    const heads = [...document.querySelectorAll('div, header, h2, h3, section')]
      .filter(e => { const t = clean(e.innerText); return t.length < 70 && headRe.test(t); })
      .filter(e => ![...e.children].some(c => headRe.test(clean(c.innerText))));
    const shelves = [];
    for (const h of heads) {
      const title = clean(h.innerText).match(headRe)[1];
      let box = h;
      while (box.parentElement && ![...box.querySelectorAll('a')].some(a => isPerfume(a.getAttribute('href'))))
        box = box.parentElement;
      if ([...box.querySelectorAll('*')].filter(e => heads.includes(e)).length > 1) continue;
      const seen = new Set(), items = [];
      for (const a of box.querySelectorAll('a')) {
        const url = a.href.split('#')[0];
        if (!isPerfume(url) || seen.has(url)) continue;
        seen.add(url);
        const img = a.querySelector('img');
        const id = (url.match(/-(\\d+)\\.html/) || [])[1];
        const src = img?.currentSrc || img?.src || '';
        const slug = url.split('/').pop().replace(/-\\d+\\.html$/, '').replace(/-/g, ' ');
        items.push({
          name: clean(img?.alt) || clean(a.title) || clean(a.getAttribute('aria-label'))
                || clean(a.innerText) || slug,
          url, brand: '',
          image: src.startsWith('http') ? src : `https://fimgs.net/mdimg/perfume-thumbs/dark-m.${id}.avif`
        });
      }
      if (items.length) shelves.push({ title, items });
    }
    if (!shelves.length) {
      const tab = [...document.querySelectorAll('a, button, [role="tab"]')].find(e =>
        clean(e.textContent).toLowerCase().startsWith('wardrobe') &&
        (e.tagName !== 'A' || (e.getAttribute('href') || '').includes('#wardrobe')));
      tab?.click();
      return 'null';
    }
    return JSON.stringify(shelves);
    """

    // Reads the Notes tab, scrolling down until "All notes loaded" appears
    static let notesJS = """
    if (!location.pathname.startsWith('/@')) return 'null';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const items = [...document.querySelectorAll('li')].filter(li =>
      li.querySelector('time[datetime]') && li.querySelector('h3 a[href*="/perfume/"]')
      && li.querySelector('.whitespace-pre-line'));
    if (!items.length) {
      const tab = [...document.querySelectorAll('a, button, [role="tab"]')].find(e =>
        clean(e.textContent).toLowerCase().startsWith('notes') &&
        (e.tagName !== 'A' || (e.getAttribute('href') || '').includes('#notes')));
      tab?.click();
      return 'null';
    }
    for (const b of document.querySelectorAll('li button'))
      if (/show more/i.test(b.textContent)) b.click();
    const done = /All notes loaded/i.test(document.body.innerText);
    if (!done) window.scrollTo(0, document.body.scrollHeight);
    const notes = items.map(li => {
      const a = li.querySelector('h3 a');
      const body = li.querySelector('.whitespace-pre-line');
      const ps = [...body.querySelectorAll('p')].map(p => p.textContent.trim());
      const img = li.querySelector('img');
      return {
        url: a.href.split('#')[0], name: clean(a.textContent),
        brand: clean(li.querySelector('h3 + p span')?.textContent),
        date: li.querySelector('time').getAttribute('datetime') || '',
        text: ps.length ? ps.join('\\n') : body.textContent.trim(),
        image: img?.currentSrc || img?.src || ''
      };
    });
    return JSON.stringify({ done, notes });
    """

    static let saveNoteJS = """
    if (!location.href.includes(must)) return 'null';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const shown = e => e && e.getClientRects().length > 0;
    const box = document.querySelector('textarea[placeholder*="private note" i]');
    if (!shown(box)) {
      const btn = [...document.querySelectorAll('button, a, [role="button"]')]
        .find(b => /^(add note|edit my note)$/i.test(clean(b.textContent)));
      if (!btn) return 'null';
      btn.click();
      return JSON.stringify({ stage: 'opening' });
    }
    const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
    setValue.call(box, text);
    box.dispatchEvent(new Event('input', { bubbles: true }));
    const save = [...document.querySelectorAll('button')]
      .find(b => clean(b.textContent) === 'Save' && shown(b));
    if (!save) return JSON.stringify({ stage: 'nosave' });
    save.click();
    return JSON.stringify({ stage: 'saved' });
    """

    static let dialogJS = """
    const box = document.querySelector('textarea[placeholder*="private note" i]');
    return JSON.stringify({ stage: box && box.getClientRects().length > 0 ? 'open' : 'closed' });
    """
}
