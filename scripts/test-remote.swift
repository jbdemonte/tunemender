// Run from the repository root with swift scripts/test-remote.swift.
// WebKit renders the same page as the bundle. Neither a listener nor a microphone is used.
import Cocoa
import WebKit

let html = try String(contentsOfFile: "assets/remote.html", encoding: .utf8)
let labels = ["track", "library", "now", "add", "queue", "search", "stale", "code", "pair", "preset", "none", "busy"]
let encoded = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: labels.map { ($0, $0) })).base64EncodedString()
let app = NSApplication.shared
let mock = #"""
const secure=__SECURE__,qr=__QR__;
const actions=[];
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
Object.defineProperty(window,'sessionStorage',{value:{getItem(){return secure?'abc':null},setItem(){},removeItem(){}}});
Object.defineProperty(document,'hidden',{value:false});
let approved=secure;
window.SpeechRecognition=class {
  constructor(){this.processLocally=false}
  static available(options){return Promise.resolve(options.processLocally?'available':'unavailable')}
  start(){if(!this.processLocally)throw Error('not local');this.onresult({results:[[{transcript:'Été'}]]});this.onend()}
  abort(){}
};
let revoked=false;
window.fetch=async(_,options)=>{
  const request=JSON.parse(options.body);actions.push(request.op);
  if(revoked)return new Response('{}',{status:403});
  if(request.op==='pair'&&request.code===(qr?'test-invitation':'12345678')&&request.token.length===64)
    return new Response(JSON.stringify({check:'654321'}));
  if(!approved)return new Response('{}',{status:202});
  if(request.op==='state')return new Response(JSON.stringify({title:'Track',id:'1',playing:true,enabled:true,
    position:12,duration:123,volume:0.6,balance:0,repeat:'off',bands:Array(10).fill(0),presets:['Rock'],revision:'one',library:'two'}));
  if(request.op==='library'&&request.query==='slow')await wait(700);
  return new Response(JSON.stringify({rows:[{id:'2',title:request.query||'Song',artist:'<em>John</em>',album:'Pop'}]}))
};
"""#
let exercise = #"""
;(async()=>{
  function check(condition,message){if(!condition)throw Error(message)}
  await wait(150);
  check(window.isSecureContext===secure,'unexpected browser context');
  if(!secure){
    if(qr){
      check(!location.hash&&actions[0]==='pair','QR fragment')
    }else{
      check($('remote').hidden&&!actions.length,'unpaired');
      $('code').value='12345678';$('pairing').requestSubmit();await wait(100)
    }
    check($('remote').hidden&&$('confirm').textContent.includes('654321'),'pending approval');
    approved=true;await poll()
  }
  check(!$('remote').hidden,'startup');
  const before=actions.length;
  window.dispatchEvent(new Event('online'));await wait(100);
  check(actions[before]==='state'&&actions.filter(op=>op==='pair').length===(secure?0:1),'reconnect');
  check($('bands').children.length===10,'eq');
  $('library').click();await wait(100);
  if(secure){
    check(!$('mic').hidden,'local voice unavailable');
    $('mic').click()
  }else{
    check($('mic').hidden,'microphone visible on HTTP');
    $('search').value='Été';$('search').dispatchEvent(new Event('input'))
  }
  await wait(350);
  check($('search').value==='Été'&&$('results').textContent.includes('Été'),'search');
  check(!actions.includes('now')&&!actions.includes('add'),'search started playback');
  check(!$('results').querySelector('em'),'markup');
  $('search').value='slow';$('search').oninput();await wait(320);
  $('search').value='fast';$('search').oninput();await wait(850);
  check($('results').textContent.includes('fast')&&!$('results').textContent.includes('slow'),'stale results');
  $('results').querySelectorAll('button')[1].click();await wait(80);
  check(actions.includes('add'),'enqueue');
  revoked=true;await poll();await wait(100);
  check($('remote').hidden&&!$('pairing').hidden&&!$('results').children.length,'revocation');
  window.verdict='PASS'
})().catch(error=>window.verdict=String(error))
"""#
let page = html.replacingOccurrences(of: "__LABELS__", with: encoded)
    .replacingOccurrences(of: "'use strict';", with: "'use strict';\n" + mock)
    .replacingOccurrences(of: "</script>", with: "\n" + exercise + "\n</script>")
let instrumented = page.replacingOccurrences(of: "<script>", with: "<script>window.onerror=(m,s,l)=>{window.verdict=m+' '+l};window.onunhandledrejection=e=>window.verdict=String(e.reason)</script><script>")
let cases = [
    ("HTTP manual", "http://192.168.1.50:54321/"),
    ("HTTP QR", "http://192.168.1.50:54321/#test-invitation"),
    ("secure context", "https://localhost/")
]
var outstanding = Set(cases.map { $0.0 })
let deadline = Date().addingTimeInterval(15)
for (name, origin) in cases {
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
    let source = instrumented
        .replacingOccurrences(of: "__SECURE__", with: String(origin.hasPrefix("https:")))
        .replacingOccurrences(of: "__QR__", with: String(origin.contains("#")))
    view.loadHTMLString(source, baseURL: URL(string: origin))
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
        MainActor.assumeIsolated {
            if Date() > deadline { print("WebKit timeout", name); exit(1) }
            guard !view.isLoading else { return }
            view.evaluateJavaScript("window.verdict||(document.readyState==='complete' && typeof actions==='undefined' ? 'script unavailable' : '')") { value, _ in
                guard let result = value as? String, !result.isEmpty else { return }
                timer.invalidate()
                print("WebKit", name, result)
                guard result == "PASS" else { exit(1) }
                outstanding.remove(name)
                if outstanding.isEmpty { exit(0) }
            }
        }
    }
}
app.run()
