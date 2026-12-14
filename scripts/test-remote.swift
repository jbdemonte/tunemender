// Run from the repository root with swift scripts/test-remote.swift.
// WebKit renders the same page as the bundle. Neither a listener nor a microphone is used.
import Cocoa
import WebKit

let html = try String(contentsOfFile: "assets/remote.html", encoding: .utf8)
let labels = ["track", "library", "now", "add", "queue", "search", "stale", "code", "pair", "preset", "none", "busy"]
let encoded = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: labels.map { ($0, $0) })).base64EncodedString()
let app = NSApplication.shared
let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
let mock = #"""
const actions=[];
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
Object.defineProperty(window,'sessionStorage',{value:{getItem(){return 'abc'},setItem(){},removeItem(){}}});
Object.defineProperty(document,'hidden',{value:false});
Object.defineProperty(window,'isSecureContext',{value:true});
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
  check(!$('remote').hidden,'startup');
  check($('bands').children.length===10,'eq');
  $('library').click();await wait(100);
  check(!$('mic').hidden,'local voice unavailable');
  $('mic').click();await wait(350);
  check($('search').value==='Été'&&$('results').textContent.includes('Été'),'voice search');
  check(!actions.includes('now')&&!actions.includes('add'),'speech started playback');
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
view.loadHTMLString(page.replacingOccurrences(of: "<script>", with: "<script>window.onerror=(m,s,l)=>{window.verdict=m+' '+l};window.onunhandledrejection=e=>window.verdict=String(e.reason)</script><script>"), baseURL: URL(string: "https://localhost/"))
let deadline = Date().addingTimeInterval(15)
Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
    MainActor.assumeIsolated {
        view.evaluateJavaScript("window.verdict||(document.readyState==='complete' && typeof actions==='undefined' ? 'script unavailable' : '')") { value, error in
            if let result = value as? String, !result.isEmpty {
                print("WebKit", result)
                exit(result == "PASS" ? 0 : 1)
            }
            if Date() > deadline { print("WebKit timeout", String(describing: error)); exit(1) }
        }
    }
}
app.run()
