// This WebKit fixture is built separately. Only the test runner launches it.
import AppKit
import WebKit

let scenario = CommandLine.arguments.dropFirst().first ?? "lobby"
let page = """
<body>
<div id="a"><button onclick="begin()">Start Homeroom test</button>PRIVATE meeting and chat text</div>
<script>
const scenario = '\(scenario)';
const log = value => window.webkit.messageHandlers.fixture.postMessage(value);
const flip = b => b.setAttribute('aria-checked', b.getAttribute('aria-checked') !== 'true');
const unsafe = () => document.querySelector('[aria-checked=true]');
let attempts = 0;
function begin() {
  const english = scenario === 'lobby';
  a.innerHTML = '<button role=switch aria-checked=true aria-label="Camera" onclick="flip(this)">cam</button>' +
    '<button role=switch aria-checked=true aria-label="Mic (⌘⇧M)" onclick="flip(this)">mic</button>' +
    (english ? '<button onclick="join()">Join now</button>' : '<button id="prejoin-join-button" onclick="join()">Rejoindre</button>');
}
function join() {
  if (unsafe()) { log('UNSAFE'); return; }
  if (scenario === 'lobby' && ++attempts === 1) { log('IGNORED'); return; }
  if (scenario !== 'lobby') { meeting(); return; }
  a.innerHTML = '<p>Someone in the meeting should let you in soon</p><button>Leave</button>';
  setTimeout(meeting, 3500);
}
function meeting() {
  a.innerHTML = '<button id="microphone-button" role=switch aria-checked=true aria-label="Mic" onclick="flip(this)">mic</button>' +
    '<button id="video-button" role=switch aria-checked=true aria-label="Camera" onclick="flip(this)">cam</button>' +
    '<button onclick="chat()">Chat</button><button id="hangup-button">Quitter</button><div id=c></div>';
  if (scenario === 'lobby') a.insertAdjacentHTML('beforeend', '<button>People</button><button>Raise</button><button>Leave</button>');
}
function chat() {
  if (unsafe()) { log('UNSAFE'); return; }
  c.innerHTML = '<div id="new-message-PRIVATE" contenteditable role=textbox aria-multiline=true aria-label="Type a message"></div>' +
    '<button aria-label="Send (⌘Enter)" onclick="send()">s</button>';
  const e = document.getElementById('new-message-PRIVATE');
  if (scenario === 'occupied') { e.textContent = 'PRIVATE draft'; log('OCCUPIED'); }
  if (scenario === 'paste') {
    e.onbeforeinput = event => { if (event.inputType === 'insertText') event.preventDefault(); };
    e.onpaste = () => log('PASTED');
  }
  if (scenario === 'mismatch') e.onbeforeinput = event => {
    event.preventDefault();
    if (!e.textContent) { e.textContent = 'PRIVATE changed text'; log('CHANGED'); }
  };
  e.oninput = () => {
    if (scenario === 'occupied') log('OVERWROTE');
    if (e.textContent === 'gm po, present ñ 🙏' && scenario === 'draft') log('DRAFTED');
  };
}
function send() {
  const e = document.getElementById('new-message-PRIVATE');
  log(['lobby', 'paste'].includes(scenario) && e.textContent === 'gm po, present ñ 🙏' ? 'SUBMITTED' : 'WRONG');
  e.textContent = '';
}
</script></body>
"""

final class Events: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let event = message.body as? String { FileHandle.standardOutput.write(Data((event + "\n").utf8)) }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menu = NSMenu()
let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
let editItem = NSMenuItem()
editItem.submenu = edit
menu.addItem(editItem)
app.mainMenu = menu
let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 500), styleMask: [.titled, .closable], backing: .buffered, defer: false)
let web = WKWebView(frame: .zero)
web.configuration.userContentController.add(Events(), name: "fixture")
window.contentView = web
web.loadHTMLString(page, baseURL: nil)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
