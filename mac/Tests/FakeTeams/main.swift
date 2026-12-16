// A stand-in for Teams in CI: pre-join (mic and camera ON), lobby, meeting, then chat.
import AppKit
import WebKit
let page = """
<body><div id=a><button role=switch aria-checked=true aria-label="Camera" onclick="flip(this)">cam</button>
<button role=switch aria-checked=true aria-label="Mic (⌘⇧M)" onclick="flip(this)">mic</button>
<button onclick="join()">Join now</button></div><script>
const flip=b=>b.setAttribute('aria-checked',b.getAttribute('aria-checked')!='true');
function join(){if(document.querySelector('[aria-checked=true]')){document.title='LEAK';return}
a.innerHTML='<p>Someone in the meeting should let you in soon</p><button>Leave</button>';
setTimeout(()=>{a.innerHTML='<button>People</button><button>Raise</button><button onclick="chat()">Chat</button><button>Leave</button><div id=c></div>'},4000)}
function chat(){c.innerHTML='<ul id=l></ul><div id="new-message-1" contenteditable role=textbox aria-multiline=true aria-label="Type a message"></div><button aria-label="Send (⌘Enter)" onclick="send()">s</button>'}
function send(){const e=document.getElementById('new-message-1');l.innerHTML+='<li>'+e.textContent+'</li>';e.textContent=''}
</script></body>
"""
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 500), styleMask: [.titled, .closable], backing: .buffered, defer: false)
let web = WKWebView(frame: .zero)
window.contentView = web
web.loadHTMLString(page, baseURL: nil)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
