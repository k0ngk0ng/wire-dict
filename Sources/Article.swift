import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class ArticleHandler: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate {
    let desk: Desk
    let popup: Bool
    var displayed: UUID?
    var entries = [Entry]()
    var jobs = [ObjectIdentifier: Task<Void, Never>]()
    var expected = ""

    init(_ desk: Desk, popup: Bool) {
        self.desk = desk
        self.popup = popup
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let book = entries.first(where: { $0.id == url.host })?.book else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let ident = ObjectIdentifier(task)
        let storage = desk.shelf
        let job = Task {
            defer { jobs[ident] = nil }
            do {
                let data = try await Task.detached(priority: .userInitiated) { try storage.resource(url.path, in: book) }
                    .value
                guard !Task.isCancelled else { return }
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                guard
                    let response = HTTPURLResponse(
                        url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                        headerFields: [
                            "Content-Type": mime, "Access-Control-Allow-Origin": "*", "Content-Length": String(data.count),
                        ])
                else { throw URLError(.badServerResponse) }
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            } catch {
                if !Task.isCancelled { task.didFailWithError(error) }
            }
        }
        jobs[ident] = job
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        jobs.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let url = action.request.url
        let scheme = url?.scheme?.lowercased()
        if scheme == "about" || scheme == "gdres" && url?.host == "reader" {
            decisionHandler(.allow)
        } else {
            if action.navigationType == .linkActivated, ["https", "http"].contains(scheme), let url {
                openExternal(url)
            }
            decisionHandler(.cancel)
        }
    }

    private func openExternal(_ url: URL) {
        #if os(macOS)
            NSWorkspace.shared.open(url)
        #else
            UIApplication.shared.open(url)
        #endif
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let object = message.body as? [String: Any], let action = object["kind"] as? String,
            let token = object["token"] as? String, token == displayed?.uuidString
        else { return }
        let value = object["value"] as? String ?? ""
        let index = object["i"] as? Int ?? 0
        #if EXERCISE
            print("WebKit", action, value, index)
        #endif
        switch action {
        case "ready": if !popup && expected == desk.current { desk.rendered = expected }
        case "scroll":
            if !popup {
                if entries.indices.contains(index), desk.chosen != entries[index].id { desk.chosen = entries[index].id }
                if let y = object["value"] as? Double { desk.remember(y) }
            }
        case "lookup", "background":
            guard !value.isEmpty, value.count < 512 else { return }
            #if os(macOS)
                if popup { desk.owner?.quick(value) } else { desk.open(value, background: action == "background") }
            #else
                desk.open(value, keepSearch: true)
            #endif
        case "play": if entries.indices.contains(index) { desk.play(value, entries[index].book) }
        case "pronounce": desk.pronounce(expected, entries: entries)
        case "link":
            if let url = URL(string: value), ["https", "http"].contains(url.scheme) { openExternal(url) }
        default: break
        }
    }
}

#if os(macOS)
    struct ArticleView: NSViewRepresentable {
        @ObservedObject var desk: Desk
        var popup = false
        var popupEntries = [Entry]()
        var popupWord = ""
        var popupID = UUID()

        func makeCoordinator() -> ArticleHandler { ArticleHandler(desk, popup: popup) }

        func makeNSView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.setURLSchemeHandler(context.coordinator, forURLScheme: "gdres")
            config.userContentController.add(context.coordinator, name: "reader")
            let view = WKWebView(frame: .zero, configuration: config)
            view.setValue(false, forKey: "drawsBackground")
            view.navigationDelegate = context.coordinator
            view.allowsMagnification = true
            if !popup { desk.web = view }
            return view
        }

        static func dismantleNSView(_ view: WKWebView, coordinator: ArticleHandler) {
            view.stopLoading()
            view.configuration.userContentController.removeScriptMessageHandler(forName: "reader")
            view.navigationDelegate = nil
        }

        func updateNSView(_ view: WKWebView, context: Context) {
            let handler = context.coordinator
            let token = popup ? popupID : desk.generation
            guard handler.displayed != token, popup || !desk.loading else { return }
            let entries = popup ? popupEntries : desk.results
            let word = popup ? popupWord : desk.current
            handler.displayed = token
            handler.expected = word
            handler.entries = entries
            let html = Layout.page(entries, word, desk.prefs, popup, token, popup ? 0 : desk.restoreY)
            view.loadHTMLString(html, baseURL: URL(string: "gdres://reader/"))
        }
    }

#endif
enum Layout {
    static func page(
        _ entries: [Entry], _ word: String, _ prefs: Preferences, _ popup: Bool, _ token: UUID, _ position: Double
    ) -> String {
        let font = Int(prefs.font) - (popup ? 1 : 0)
        let neutral =
            prefs.reading
            ? "body,body *:not(img,svg,path,audio,video){font-family:-apple-system,'PingFang SC',sans-serif!important;color:inherit!important;background-color:transparent!important;line-height:1.7!important;font-size:inherit!important}body b,body strong,body h1,body h2{font-weight:650!important}"
            : ""
        let sections = entries.enumerated().map { i, item in
            let article = item.html.replacingOccurrences(
                of: #"(?i)((?:src|href)\s*=\s*['"])\\+"#, with: "$1", options: .regularExpression)
            let inner = """
                <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src gdres: data:; media-src gdres: data:; font-src gdres: data:; style-src 'unsafe-inline' gdres:; script-src 'none'; form-action 'none';">
                <base href="gdres://\(item.id)/">
                <style>:root{color-scheme:light dark}body{font: \(font)px/1.62 -apple-system,'PingFang SC',sans-serif;margin:0;padding:0 2px;color: #203141;overflow-wrap:anywhere}a{color:#147c9d;cursor:pointer;text-decoration:none}a:hover{text-decoration:underline}img,video,table{max-width:100%}p{margin:.5em 0}h1,h2,h3{margin:.35em 0}hr{border:none;border-top:1px solid #8498a444}@media(prefers-color-scheme:dark){body{color:#e6e9ee}a{color:#81cde7}}\(neutral)</style></head><body>\(article)</body></html>
                """
            return """
                <section id="s\(i)"><button class="source" aria-expanded="true" onclick="toggleBook(\(i))"><span class="chevron">⌄</span>\(item.book.title.escaped)</button><iframe title="\(item.book.title.escaped)" sandbox="allow-same-origin allow-scripts" scrolling="no" srcdoc="\(inner.escaped)"></iframe></section>
                """
        }.joined()
        let sound = entries.contains { $0.html.range(of: "sound://", options: .caseInsensitive) != nil }
        let pronounce =
            (prefs.voice || sound)
            ? """
            <button class="speaker" title="\(sound ? "词典发音" : "系统朗读")" aria-label="发音" onclick="send('pronounce')"><svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.8"><path d="M3 9h4l5-4v14l-5-4H3zM16 8q4 4 0 8M19 5q7 7 0 14"/></svg></button>
            """ : ""
        return """
            <!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><style>
            :root{--text:#192b38;--accent:#176c89;--muted:#647888;--border:#8296a437}
            @media(prefers-color-scheme:dark){:root{--text:#f0f2f4;--accent:#87d0ea;--muted:#afc2cc}}
            body{margin:0;font:15px -apple-system;color:var(--text)}
            main{max-width:880px;margin:0 auto;padding:\(popup ? "0 4px 16px" : "22px clamp(24px,6vw,68px) 70px")}
            button{border:0;background:transparent;cursor:pointer;color:inherit;padding:0;font:inherit}
            h1{display:flex;align-items:center;gap:16px;font:600 52px/1.22 Baskerville,Georgia,serif;letter-spacing:-.4px;margin:0 0 20px;overflow-wrap:anywhere}
            .speaker{color:var(--accent);border-radius:50%;display:grid;place-items:center;width:36px;height:36px;background:#6ba5bc1b;flex-shrink:0}
            .source{padding:18px 0 15px;display:flex;align-items:baseline;font-weight:600;color:var(--accent);text-align:left;gap:9px}
            .chevron{font-size:17px;transform:translateY(-2px)}
            .source[aria-expanded=false] .chevron{transform:rotate(-90deg)}
            iframe{border:0;width:100%;display:block;height:1px}
            section{border-top:1px solid var(--border);padding-bottom:24px}
            section.closed iframe{display:none}section.closed{padding-bottom:0}
            @media (max-width:640px){main{padding:12px 19px 48px}h1{font-size:40px;margin-bottom:15px;gap:12px}.source{min-height:44px;padding:13px 0}.speaker{width:40px;height:40px}section{padding-bottom:12px}}
            .popup .source,.popup h1{display:none}.popup section{border:0;padding:0}
            </style></head><body class="\(popup ? "popup" : "main")"><main><h1>\(word.escaped)\(pronounce)</h1>\(sections)</main>
            <script>
            const frames=[...document.querySelectorAll('iframe')],parts=[...document.querySelectorAll('section')];
            function send(kind,value='',i=0){window.webkit.messageHandlers.reader.postMessage({kind,value,i,token:'\(token.uuidString)'})}
            function fit(f){const b=f.contentDocument.body;if(b)f.style.height=Math.ceil(b.getBoundingClientRect().height+parseFloat(getComputedStyle(b).marginBottom||0)+24)+'px'}
            function toggleBook(i){let s=parts[i];s.querySelector('button').setAttribute('aria-expanded',!s.classList.toggle('closed'));fit(frames[i])}
            function go(i){if(parts[i].classList.contains('closed'))toggleBook(i);parts[i].scrollIntoView({block:'start'})}
            function decode(x){try{return decodeURIComponent(x)}catch{return x}}
            function adapt(f){
              const doc=f.contentDocument, body=doc.body;
              if(!body)return;
              if(f.revert){f.revert();f.revert=null}
              if(!matchMedia('(prefers-color-scheme:dark)').matches)return;
              const parse=v=>v.match(/^rgba?[(]/)?v.match(/[0-9.]+/g).map(Number):null;
              const tone=(c,kind)=>{
                const [r,g,b,a=1]=c,lo=Math.min(r,g,b),hi=Math.max(r,g,b),span=hi-lo;
                if(kind==='color'){
                  if(span<24)return hi<62?'#e6ebf1':hi<174?'#b9c3cd':'#dce3eb';
                  const values=[r,g,b].map(v=>(v-lo)/span);
                  let floor=hi<90?175:span<60?165:135;
                  const calc=()=>values.map((v,i)=>Math.round(floor+v*([247,232,255][i]-floor)));
                  const lum=v=>v.reduce((s,n,i)=>s+[.2126,.7152,.0722][i]*((n/255+.055)/1.055)**2.4,0);
                  while(lum(calc())<.49&&floor<205)floor+=6;
                  return 'rgb('+calc().join(',')+')'
                }
                if(kind==='border')return span<25?'#475462':tone(c,'color');
                if(span<28)return 'rgb(43,48,55)';
                return 'rgb('+[r,g,b].map((v,i)=>Math.round([37,40,46][i]+29*(v-lo)/span)).join(',')+')'
              };
              const changes=[];
              const tint=(el,property,color)=>{changes.push([el,property,color,el.style.getPropertyValue(property),el.style.getPropertyPriority(property)])};
              for(const el of [doc.documentElement,body,...body.querySelectorAll('*')]){
                if(/^(SCRIPT|STYLE|META|LINK|SOURCE|BR|SVG|PATH|IMG|VIDEO|AUDIO)$/i.test(el.tagName))continue;
                const style=f.contentWindow.getComputedStyle(el),fg=parse(style.color),bg=parse(style.backgroundColor);
                if(fg&&fg[3]!==0)tint(el,'color',tone(fg,'color'));
                if(bg&&(bg[3]??1)>0)tint(el,'background-color',el===body||el===doc.documentElement?'transparent':tone(bg,'background'));
                for(const side of ['Top','Bottom','Left','Right']){
                  if(style['border'+side+'Style']==='none')continue;
                  const stroke=parse(style['border'+side+'Color']);
                  if(stroke&&stroke[3]!==0)tint(el,'border-'+side.toLowerCase()+'-color',tone(stroke,'border'));
                }
              }
              changes.forEach(([el,key,val])=>el.style.setProperty(key,val,'important'));
              f.revert=()=>changes.forEach(([el,key,val,old,priority])=>old?el.style.setProperty(key,old,priority):el.style.removeProperty(key));
            }
            matchMedia('(prefers-color-scheme:dark)').addEventListener('change',()=>frames.forEach(f=>{adapt(f);fit(f)}));
            function handle(f,i){
              const d=f.contentDocument;if(!d||!d.body)return;
              adapt(f);
              const ro=new ResizeObserver(()=>fit(f));ro.observe(d.body);fit(f);
              d.addEventListener('click',e=>{
                const a=e.target.closest('a');if(!a)return;
                let url=a.getAttribute('href')||'';e.preventDefault();
                if(url.startsWith('#')){let dest=d.getElementById(decode(url.slice(1)))||d.getElementsByName(url.slice(1))[0];if(dest)window.scrollBy(0,f.getBoundingClientRect().top+dest.getBoundingClientRect().top-18);return}
                if(/^sound:/i.test(url)){send('play',url.replace(/^sound:\\/*/i,''),i);return}
                if(/^https?:/i.test(url)){send('link',url,i);return}
                if(/^(entry|bword|gdlookup):/i.test(url)){send(e.metaKey?'background':'lookup',decode(url.replace(/^(entry|bword|gdlookup):\\/*/i,'').split('#')[0]),i)}
              });
              if(\(prefs.doubleClick))d.addEventListener('dblclick',e=>{if(!e.target.closest('a')){let t=f.contentWindow.getSelection().toString().trim();if(t)send(e.metaKey?'background':'lookup',t,i)}});
            }
            let scrolling=false;
            window.onscroll=()=>{if(scrolling)return;scrolling=true;requestAnimationFrame(()=>{let i=0;parts.forEach((s,j)=>{if(s.getBoundingClientRect().top<innerHeight*.36)i=j});if(scrollY>1&&scrollY+innerHeight>=document.documentElement.scrollHeight-2)i=parts.length-1;send('scroll',scrollY,i);scrolling=false})};
            window.onload=()=>{frames.forEach(handle);requestAnimationFrame(()=>{scrollTo(0,\(position));send('ready')})};
            </script></body></html>
            """
    }
}
