//! Teams through UI Automation: open a meeting, press Join with mic and camera off, read
//! whether we are in the lobby or the meeting, and type the attendance line into meeting chat.
//! Port of TeamsMeeting.cs and TeamsChat.cs. Every call here blocks; run it on a worker thread.

use crate::links::{desktop_link, valid_chat_message};
use crate::log;
use crate::paths;
use crate::policy::{classify_status, Phase};
use crate::prefs::ChatMode;
use std::collections::HashSet;
use std::mem::ManuallyDrop;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::sleep;
use std::time::{Duration, Instant};
use windows::core::{Error, Interface, Result, BOOL, BSTR, HRESULT};
use windows::Win32::Foundation::{E_ABORT, HWND, LPARAM};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED};
use windows::Win32::System::Diagnostics::ToolHelp::{CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS};
use windows::Win32::System::Variant::{VariantClear, VARIANT, VT_BSTR};
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::Input::KeyboardAndMouse::{SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE, VIRTUAL_KEY};
use windows::Win32::UI::WindowsAndMessaging::{EnumWindows, GetForegroundWindow, GetWindowThreadProcessId, IsIconic, IsWindowVisible, SetForegroundWindow, ShowWindowAsync, SW_RESTORE};

const CAMERA_NAMES: &[&str] = &["Camera", "Video", "Camera toggle"];
const CAMERA_OFF: &[&str] = &["Turn camera on", "Turn your camera on", "Turn video on", "Turn camera on (Ctrl+Shift+O)"];
const CAMERA_ON: &[&str] = &["Turn camera off", "Turn your camera off", "Turn video off", "Turn camera off (Ctrl+Shift+O)"];
const MIC_NAMES: &[&str] = &["Mic", "Microphone", "Microphone toggle"];
const MIC_OFF: &[&str] = &["Unmute microphone", "Unmute mic", "Turn microphone on", "Turn your mic on", "Unmute mic (Ctrl+Shift+M)"];
const MIC_ON: &[&str] = &["Mute microphone", "Mute mic", "Turn microphone off", "Turn your mic off", "Mute mic (Ctrl+Shift+M)"];
const LOBBY_MESSAGES: &[&str] = &[
    "Someone in the meeting should let you in soon", "Someone in the meeting should let you in soon.",
    "We've let people know you're waiting", "We've let people know you're waiting.", "We’ve let people know you’re waiting.",
    "When the meeting starts, we'll let people know you're waiting.", "When the meeting starts, we’ll let people know you’re waiting.",
    "Please wait for the organizer to let you in.",
];
const LOBBY_LABELS: &[&str] = &["Waiting in the lobby", "Waiting in lobby", "Waiting to be admitted"];
const JOIN_LABELS: &[&str] = &["Join now"];
const ATTENDEE_ACTIONS: &[&str] = &["People", "Show participants", "Hide participants", "Participants", "People (Ctrl+Shift+U)"];
const MEETING_ACTIONS: &[&str] = &["Raise", "Raise hand", "React", "Share", "Share content", "Show conversation", "Chat"];
const LEAVE_ACTIONS: &[&str] = &["Leave", "Leave meeting", "Hang up", "Leave (Ctrl+Shift+H)"];

const CHAT_PANE_LABELS: &[&str] = &["Meeting chat", "Meeting conversation"];
const CHAT_BUTTONS: &[&str] = &["Show conversation", "Show chat", "Open meeting chat", "Chat", "Chat (Ctrl+Shift+G)"];
const COMPOSE_LABELS: &[&str] = &[
    "Type a message", "Type a message…", "Type a message...", "Type a new message", "Type a message here",
    "Message compose box", "Compose message", "Enter a message", "Message",
];
const SEND_LABELS: &[&str] = &["Send", "Send message", "Send (Enter)", "Send message (Enter)"];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChatResult {
    Drafted,
    Submitted,
    Unconfirmed,
}

/// A Teams meeting window, remembered by handle and owning process.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MeetingWindow {
    pub hwnd: isize,
    pid: u32,
}

impl MeetingWindow {
    fn new(hwnd: HWND) -> Self {
        let mut pid = 0;
        unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
        MeetingWindow { hwnd: hwnd.0 as isize, pid }
    }
    fn handle(&self) -> HWND {
        HWND(self.hwnd as *mut _)
    }
    pub fn exists(&self) -> bool {
        let mut current = 0;
        unsafe { GetWindowThreadProcessId(self.handle(), Some(&mut current)) != 0 && current == self.pid }
    }
    pub fn focus(&self) -> bool {
        if !self.exists() {
            return false;
        }
        unsafe {
            if IsIconic(self.handle()).as_bool() {
                let _ = ShowWindowAsync(self.handle(), SW_RESTORE);
            }
            let _ = SetForegroundWindow(self.handle());
        }
        true
    }
}

pub struct JoinResult {
    pub window: Option<MeetingWindow>,
    pub requested: bool,
}

pub type Cancel = Arc<AtomicBool>;

fn check(cancel: &Cancel) -> Result<()> {
    if cancel.load(Ordering::Relaxed) {
        Err(Error::from(E_ABORT))
    } else {
        Ok(())
    }
}

pub fn is_cancelled(error: &Error) -> bool {
    error.code() == E_ABORT
}

// ---- COM and UI Automation helpers ----

/// One UI Automation client per worker thread (multithreaded apartment).
pub struct Uia {
    automation: ManuallyDrop<IUIAutomation>,
}

impl Uia {
    pub fn new() -> Result<Uia> {
        unsafe {
            CoInitializeEx(None, COINIT_MULTITHREADED).ok()?;
            let automation = CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER);
            if automation.is_err() {
                CoUninitialize();
            }
            Ok(Uia { automation: ManuallyDrop::new(automation?) })
        }
    }

    fn window(&self, target: &MeetingWindow) -> Result<IUIAutomationElement> {
        unsafe { self.automation.ElementFromHandle(target.handle()) }
    }

    fn names(&self, names: &[&str]) -> Result<IUIAutomationCondition> {
        let mut condition: Option<IUIAutomationCondition> = None;
        for name in names {
            let value = OwnedVariant::bstr(name);
            let next = unsafe { self.automation.CreatePropertyConditionEx(UIA_NamePropertyId, &value.0, PropertyConditionFlags_IgnoreCase)? };
            condition = Some(match condition {
                None => next,
                Some(previous) => unsafe { self.automation.CreateOrCondition(&previous, &next)? },
            });
        }
        condition.ok_or_else(|| Error::from(HRESULT(-1)))
    }

    fn matches(&self, window: &IUIAutomationElement, names: &[&str]) -> Result<Vec<IUIAutomationElement>> {
        let condition = self.names(names)?;
        let found = unsafe { window.FindAll(TreeScope_Descendants, &condition)? };
        let count = unsafe { found.Length()? };
        Ok((0..count).filter_map(|i| unsafe { found.GetElement(i) }.ok()).collect())
    }

    /// Teams often exposes the same action twice (toolbar plus overflow). Prefer an enabled,
    /// on-screen match that supports `pattern`.
    fn find_control(&self, window: &IUIAutomationElement, names: &[&str], pattern: UIA_PATTERN_ID) -> Option<IUIAutomationElement> {
        let mut control: Option<IUIAutomationElement> = None;
        let mut enabled = false;
        for item in self.matches(window, names).ok()? {
            if offscreen(&item) || unsafe { item.GetCurrentPattern(pattern) }.is_err() {
                continue;
            }
            let item_enabled = is_enabled(&item);
            if control.is_none() || (!enabled && item_enabled) {
                control = Some(item);
                enabled = item_enabled;
            }
        }
        control
    }

    fn same(&self, a: &IUIAutomationElement, b: &IUIAutomationElement) -> bool {
        unsafe { self.automation.CompareElements(a, b) }.map(|v| v.as_bool()).unwrap_or(false)
    }
}

impl Drop for Uia {
    fn drop(&mut self) {
        // Release the automation object while COM is still initialized on this thread.
        unsafe {
            ManuallyDrop::drop(&mut self.automation);
            CoUninitialize();
        }
    }
}

struct OwnedVariant(VARIANT);

impl OwnedVariant {
    fn bstr(text: &str) -> Self {
        let mut value = VARIANT::default();
        unsafe {
            let inner = &mut *value.Anonymous.Anonymous;
            inner.vt = VT_BSTR;
            inner.Anonymous.bstrVal = ManuallyDrop::new(BSTR::from(text));
        }
        OwnedVariant(value)
    }
}

impl Drop for OwnedVariant {
    fn drop(&mut self) {
        let _ = unsafe { VariantClear(&mut self.0) };
    }
}

fn name(element: &IUIAutomationElement) -> String {
    unsafe { element.CurrentName() }.map(|n| n.to_string()).unwrap_or_default()
}
fn offscreen(element: &IUIAutomationElement) -> bool {
    unsafe { element.CurrentIsOffscreen() }.map(|v| v.as_bool()).unwrap_or(true)
}
fn is_enabled(element: &IUIAutomationElement) -> bool {
    unsafe { element.CurrentIsEnabled() }.map(|v| v.as_bool()).unwrap_or(false)
}
fn control_type(element: &IUIAutomationElement) -> UIA_CONTROLTYPE_ID {
    unsafe { element.CurrentControlType() }.unwrap_or_default()
}
fn automation_id(element: &IUIAutomationElement) -> String {
    unsafe { element.CurrentAutomationId() }.map(|n| n.to_string()).unwrap_or_default()
}
fn pattern<T: Interface>(element: &IUIAutomationElement, id: UIA_PATTERN_ID) -> Option<T> {
    unsafe { element.GetCurrentPatternAs::<T>(id) }.ok()
}
fn contains(list: &[&str], label: &str) -> bool {
    list.iter().any(|item| item.eq_ignore_ascii_case(label))
}
fn overlaps(found: &HashSet<String>, list: &[&str]) -> bool {
    list.iter().any(|item| found.contains(&item.to_lowercase()))
}

// ---- Windows of the Teams app ----

fn teams_processes() -> HashSet<u32> {
    let mut found = HashSet::new();
    unsafe {
        let Ok(snapshot) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return found };
        let mut entry = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut more = Process32FirstW(snapshot, &mut entry).is_ok();
        while more {
            let end = entry.szExeFile.iter().position(|&c| c == 0).unwrap_or(entry.szExeFile.len());
            let exe = String::from_utf16_lossy(&entry.szExeFile[..end]);
            if exe.eq_ignore_ascii_case("ms-teams.exe") || exe.eq_ignore_ascii_case("Teams.exe") {
                found.insert(entry.th32ProcessID);
            }
            more = Process32NextW(snapshot, &mut entry).is_ok();
        }
        let _ = windows::Win32::Foundation::CloseHandle(snapshot);
    }
    found
}

unsafe extern "system" fn collect(hwnd: HWND, state: LPARAM) -> BOOL {
    let list = &mut *(state.0 as *mut Vec<HWND>);
    list.push(hwnd);
    BOOL(1)
}

fn teams_windows() -> Vec<HWND> {
    let processes = teams_processes();
    if processes.is_empty() {
        return Vec::new();
    }
    let mut all: Vec<HWND> = Vec::new();
    unsafe {
        let _ = EnumWindows(Some(collect), LPARAM(&mut all as *mut Vec<HWND> as isize));
    }
    all.into_iter()
        .filter(|&hwnd| {
            let mut pid = 0;
            unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
            processes.contains(&pid) && unsafe { IsWindowVisible(hwnd) }.as_bool()
        })
        .collect()
}

struct PreJoin {
    hwnd: HWND,
    window: IUIAutomationElement,
    join: IUIAutomationElement,
}

fn find_pre_join(uia: &Uia) -> Vec<PreJoin> {
    teams_windows()
        .into_iter()
        .filter_map(|hwnd| {
            let window = unsafe { uia.automation.ElementFromHandle(hwnd) }.ok()?;
            let join = uia.find_control(&window, JOIN_LABELS, UIA_InvokePatternId)?;
            Some(PreJoin { hwnd, window, join })
        })
        .collect()
}

// ---- Joining ----

/// Opens the meeting in the Teams app and presses Join with mic and camera off.
/// `observe` hears about the meeting window as soon as it appears, before Join is pressed.
pub fn open_and_join(url: &str, cancel: &Cancel, observe: &Mutex<Option<MeetingWindow>>) -> Result<JoinResult> {
    let uia = Uia::new()?;
    let baseline: Vec<IUIAutomationElement> = find_pre_join(&uia).into_iter().map(|screen| screen.join).collect();
    check(cancel)?;
    let link = desktop_link(url).ok_or_else(|| Error::from(HRESULT(-1)))?;
    if let Err(error) = paths::open(&link) {
        log::warn(format!("The Teams app protocol did not open: {error}"));
        if let Err(fallback) = paths::open(url) {
            log::error("Open meeting in browser", fallback);
        }
        return Ok(JoinResult { window: None, requested: false });
    }

    // A slow first scan must not skip the join: keep watching for the new pre-join window.
    let started = Instant::now();
    let mut tracked: Option<HWND> = None;
    let mut pressed_at: Option<Instant> = None;
    let mut presses = 0;
    while started.elapsed() < Duration::from_secs(60) {
        check(cancel)?;
        if let Some(pressed) = pressed_at {
            // Give Teams time to transition. Retry only on the same pre-join
            // window, after checking both devices again on the new scan.
            if pressed.elapsed() < Duration::from_secs(3) {
                sleep(Duration::from_millis(200));
                continue;
            }
            let target = *observe.lock().unwrap();
            if presses >= 3 || target.and_then(|t| read_status_with(&uia, &t)) != Some(Phase::NeedsAttention) {
                return Ok(JoinResult { window: target, requested: true });
            }
        }
        let screens = find_pre_join(&uia);
        let fresh = screens.into_iter().find(|screen| {
            !baseline.iter().any(|old| uia.same(old, &screen.join)) && tracked.map_or(true, |t| t == screen.hwnd)
        });
        if let Some(screen) = fresh {
            if tracked.is_none() {
                tracked = Some(screen.hwnd);
                *observe.lock().unwrap() = Some(MeetingWindow::new(screen.hwnd));
            }
            match try_join_pre_join(&uia, &screen.window, &screen.join, cancel) {
                Ok(true) => {
                    pressed_at = Some(Instant::now());
                    presses += 1;
                }
                Err(error) if is_cancelled(&error) => return Err(error),
                _ => {}
            }
        }
        sleep(Duration::from_millis(500));
    }
    log::warn(format!("Teams did not present a joinable pre-join screen for {}.", log::redact(url)));
    Ok(JoinResult { window: *observe.lock().unwrap(), requested: false })
}

fn try_join_pre_join(uia: &Uia, window: &IUIAutomationElement, join: &IUIAutomationElement, cancel: &Cancel) -> Result<bool> {
    check(cancel)?;
    // Re-read changed controls on a later pass before pressing Join.
    if !device_matches(uia, window, CAMERA_NAMES, CAMERA_OFF, CAMERA_ON) {
        return Ok(false);
    }
    if !no_audio(uia, window) && !device_matches(uia, window, MIC_NAMES, MIC_OFF, MIC_ON) {
        return Ok(false);
    }
    check(cancel)?;
    if !is_enabled(join) {
        return Ok(false);
    }
    let Some(invoke) = pattern::<IUIAutomationInvokePattern>(join, UIA_InvokePatternId) else { return Ok(false) };
    unsafe { invoke.Invoke()? };
    Ok(true)
}

/// True when the device is already off. Otherwise switches it off and returns false so the
/// next pass re-reads the screen.
fn device_matches(uia: &Uia, window: &IUIAutomationElement, names: &[&str], off: &[&str], on: &[&str]) -> bool {
    let actions: Vec<&str> = off.iter().chain(on.iter()).copied().collect();
    let action = uia
        .find_control(window, &actions, UIA_TogglePatternId)
        .or_else(|| uia.find_control(window, &actions, UIA_InvokePatternId));
    if let Some(action) = action {
        let label = name(&action);
        if contains(off, &label) {
            return true;
        }
        if !contains(on, &label) {
            return false;
        }
        if is_enabled(&action) {
            if let Some(toggle) = pattern::<IUIAutomationTogglePattern>(&action, UIA_TogglePatternId) {
                let _ = unsafe { toggle.Toggle() };
            } else if let Some(invoke) = pattern::<IUIAutomationInvokePattern>(&action, UIA_InvokePatternId) {
                let _ = unsafe { invoke.Invoke() };
            }
        }
        return false;
    }
    if let Some(button) = uia.find_control(window, names, UIA_TogglePatternId) {
        if let Some(toggle) = pattern::<IUIAutomationTogglePattern>(&button, UIA_TogglePatternId) {
            let state = unsafe { toggle.CurrentToggleState() }.unwrap_or(ToggleState_Indeterminate);
            if state == ToggleState_Off {
                return true;
            }
            if state != ToggleState_Indeterminate && is_enabled(&button) {
                let _ = unsafe { toggle.Toggle() };
            }
        }
    }
    false
}

fn no_audio(uia: &Uia, window: &IUIAutomationElement) -> bool {
    uia.find_control(window, &["Audio off", "Don't use audio"], UIA_SelectionItemPatternId)
        .and_then(|option| pattern::<IUIAutomationSelectionItemPattern>(&option, UIA_SelectionItemPatternId))
        .and_then(|selection| unsafe { selection.CurrentIsSelected() }.ok())
        .is_some_and(|selected| selected.as_bool())
}

// ---- Status ----

/// Keep COM and the search criteria on this thread. Only the window and generation cross
/// apartments. Dropping the sender lets the worker exit when its current scan returns.
pub fn status_worker(report: impl Fn(u64, Option<Phase>) + Send + 'static) -> mpsc::Sender<(u64, MeetingWindow)> {
    let (sender, requests) = mpsc::channel();
    std::thread::spawn(move || {
        let mut uia = None;
        let mut query = None;
        for (generation, target) in requests {
            if uia.is_none() {
                uia = Uia::new().ok();
            }
            let phase = uia.as_ref().and_then(|uia| {
                if query.is_none() {
                    query = StatusQuery::new(uia).ok();
                }
                query.as_ref()?.read(uia, &target)
            });
            report(generation, phase);
        }
    });
    sender
}

fn read_status_with(uia: &Uia, target: &MeetingWindow) -> Option<Phase> {
    StatusQuery::new(uia).ok()?.read(uia, target)
}

struct StatusQuery {
    condition: IUIAutomationCondition,
    cache: IUIAutomationCacheRequest,
}

impl StatusQuery {
    fn new(uia: &Uia) -> Result<Self> {
        let all = [LOBBY_MESSAGES, LOBBY_LABELS, JOIN_LABELS, ATTENDEE_ACTIONS, MEETING_ACTIONS, LEAVE_ACTIONS].concat();
        let condition = uia.names(&all)?;
        let cache = unsafe { uia.automation.CreateCacheRequest()? };
        unsafe {
            cache.SetTreeScope(TreeScope_Element)?;
            cache.SetAutomationElementMode(AutomationElementMode_None)?;
            for id in [UIA_IsOffscreenPropertyId, UIA_NamePropertyId, UIA_IsEnabledPropertyId, UIA_ControlTypePropertyId] {
                cache.AddProperty(id)?;
            }
        }
        Ok(Self { condition, cache })
    }

    fn read(&self, uia: &Uia, target: &MeetingWindow) -> Option<Phase> {
        if !target.exists() {
            return Some(Phase::Ended);
        }
        let window = uia.window(target).ok()?;
        // Each search captures a fresh snapshot. No live property reads per match.
        let found = unsafe { window.FindAllBuildCache(TreeScope_Descendants, &self.condition, &self.cache) }.ok()?;
        let count = unsafe { found.Length() }.ok()?;
        let mut labels = HashSet::new();
        let mut actions = HashSet::new();
        for i in 0..count {
            let Ok(item) = (unsafe { found.GetElement(i) }) else { continue };
            if unsafe { item.CachedIsOffscreen() }.map(|v| v.as_bool()).unwrap_or(true) {
                continue;
            }
            let Ok(name) = (unsafe { item.CachedName() }) else { continue };
            let label = name.to_string().to_lowercase();
            if unsafe { item.CachedIsEnabled() }.is_ok_and(|v| v.as_bool())
                && unsafe { item.CachedControlType() }.ok() == Some(UIA_ButtonControlTypeId)
            {
                actions.insert(label.clone());
            }
            labels.insert(label);
        }
        classify_status(
            overlaps(&labels, LOBBY_MESSAGES),
            overlaps(&labels, LOBBY_LABELS),
            overlaps(&labels, JOIN_LABELS),
            overlaps(&actions, ATTENDEE_ACTIONS),
            overlaps(&actions, MEETING_ACTIONS),
            overlaps(&actions, LEAVE_ACTIONS),
        )
    }
}

// ---- Meeting chat ----

pub fn update_meeting_chat(target: &MeetingWindow, mode: ChatMode, message: &str, cancel: &Cancel) -> Result<ChatResult> {
    if mode == ChatMode::Off {
        return Ok(ChatResult::Unconfirmed);
    }
    let uia = Uia::new()?;
    if !prepare_chat_draft(&uia, target, message, cancel)? {
        return Ok(ChatResult::Unconfirmed);
    }
    if mode == ChatMode::DraftOnly {
        return Ok(ChatResult::Drafted);
    }
    let window = uia.window(target)?;
    let started = Instant::now();
    while started.elapsed() < Duration::from_secs(4) {
        check(cancel)?;
        let Some(editor) = find_chat_editor(&uia, &window) else { return Ok(ChatResult::Unconfirmed) };
        if read_editor(&editor).as_deref() != Some(message) {
            return Ok(ChatResult::Unconfirmed);
        }
        if let Some(send) = find_send(&uia, &window).filter(is_enabled) {
            if read_status_with(&uia, target) != Some(Phase::InMeeting) || read_editor(&editor).as_deref() != Some(message) {
                return Ok(ChatResult::Unconfirmed);
            }
            let previous = snapshot_chat(&uia, &window, message);
            check(cancel)?;
            let Some(invoke) = pattern::<IUIAutomationInvokePattern>(&send, UIA_InvokePatternId) else { return Ok(ChatResult::Unconfirmed) };
            unsafe { invoke.Invoke()? };
            return Ok(wait_for_submission(&uia, &window, message, previous));
        }
        sleep(Duration::from_millis(200));
    }
    Ok(ChatResult::Unconfirmed)
}

fn prepare_chat_draft(uia: &Uia, target: &MeetingWindow, message: &str, cancel: &Cancel) -> Result<bool> {
    if !valid_chat_message(message) || read_status_with(uia, target) != Some(Phase::InMeeting) {
        return Ok(false);
    }
    check(cancel)?;
    let window = uia.window(target)?;
    let mut editor = find_chat_editor(uia, &window);
    if editor.is_none() {
        if !open_meeting_chat(uia, &window, cancel)? {
            return Ok(false);
        }
        let started = Instant::now();
        while started.elapsed() < Duration::from_secs(6) && editor.is_none() {
            check(cancel)?;
            sleep(Duration::from_millis(200));
            editor = find_chat_editor(uia, &window);
        }
    }
    let Some(editor) = editor else { return Ok(false) };
    if read_editor(&editor).as_deref() != Some("") {
        return Ok(false);
    }
    check(cancel)?;
    Ok(type_in_editor(uia, target, &editor, message, cancel)?
        && wait_for_draft(&editor, message, 2500, cancel)?
        && send_ready(uia, &window, cancel)?)
}

fn find_send(uia: &Uia, window: &IUIAutomationElement) -> Option<IUIAutomationElement> {
    uia.find_control(window, SEND_LABELS, UIA_InvokePatternId)
}

fn send_ready(uia: &Uia, window: &IUIAutomationElement, cancel: &Cancel) -> Result<bool> {
    let started = Instant::now();
    while started.elapsed() < Duration::from_secs(2) {
        check(cancel)?;
        if find_send(uia, window).is_some_and(|send| is_enabled(&send)) {
            return Ok(true);
        }
        sleep(Duration::from_millis(100));
    }
    Ok(false)
}

fn open_meeting_chat(uia: &Uia, window: &IUIAutomationElement, cancel: &Cancel) -> Result<bool> {
    if find_chat_pane(uia, window).is_some() {
        return Ok(true);
    }
    if let Some(expandable) = uia.find_control(window, CHAT_BUTTONS, UIA_ExpandCollapsePatternId).filter(is_enabled) {
        if let Some(chat) = pattern::<IUIAutomationExpandCollapsePattern>(&expandable, UIA_ExpandCollapsePatternId) {
            check(cancel)?;
            if unsafe { chat.CurrentExpandCollapseState() }? == ExpandCollapseState_Collapsed {
                unsafe { chat.Expand()? };
            }
            return Ok(true);
        }
    }
    let Some(button) = uia.find_control(window, CHAT_BUTTONS, UIA_InvokePatternId).filter(is_enabled) else { return Ok(false) };
    check(cancel)?;
    let Some(invoke) = pattern::<IUIAutomationInvokePattern>(&button, UIA_InvokePatternId) else { return Ok(false) };
    unsafe { invoke.Invoke()? };
    Ok(true)
}

fn find_chat_pane(uia: &Uia, window: &IUIAutomationElement) -> Option<IUIAutomationElement> {
    uia.matches(window, CHAT_PANE_LABELS).ok()?.into_iter().find(|item| !offscreen(item))
}

fn find_chat_editor(uia: &Uia, window: &IUIAutomationElement) -> Option<IUIAutomationElement> {
    find_chat_pane(uia, window)?;
    let mut found = None;
    let mut best = -1;
    for item in uia.matches(window, COMPOSE_LABELS).ok()? {
        let kind = control_type(&item);
        let focusable = unsafe { item.CurrentIsKeyboardFocusable() }.map(|v| v.as_bool()).unwrap_or(false);
        if offscreen(&item) || !is_enabled(&item) || !focusable || (kind != UIA_EditControlTypeId && kind != UIA_DocumentControlTypeId) {
            continue;
        }
        let mut score = 0;
        if kind == UIA_DocumentControlTypeId {
            score += 2;
        }
        if automation_id(&item).starts_with("new-message-") {
            score += 4;
        }
        if score > best {
            best = score;
            found = Some(item);
        }
    }
    found
}

fn read_editor(editor: &IUIAutomationElement) -> Option<String> {
    let text = if let Some(value) = pattern::<IUIAutomationValuePattern>(editor, UIA_ValuePatternId) {
        unsafe { value.CurrentValue() }.ok()?.to_string()
    } else if let Some(text) = pattern::<IUIAutomationTextPattern>(editor, UIA_TextPatternId) {
        unsafe { text.DocumentRange().and_then(|range| range.GetText(256)) }.ok()?.to_string()
    } else {
        return None;
    };
    // Teams' WebView2 composer exposes its visible placeholder as the value of an empty draft.
    if (text == "Type a message\n" || text == "Type a message\r\n")
        && automation_id(editor).starts_with("new-message-")
        && name(editor) == "Type a message"
    {
        return Some(String::new());
    }
    Some(text.trim_end_matches(['\r', '\n', '\u{200b}']).to_string())
}

fn wait_for_draft(editor: &IUIAutomationElement, message: &str, milliseconds: u64, cancel: &Cancel) -> Result<bool> {
    let started = Instant::now();
    while started.elapsed() < Duration::from_millis(milliseconds) {
        check(cancel)?;
        match read_editor(editor) {
            Some(draft) if draft == message => return Ok(true),
            Some(draft) if message.starts_with(&draft) => {}
            _ => return Ok(false),
        }
        sleep(Duration::from_millis(120));
    }
    Ok(false)
}

fn foreground_is(target: &MeetingWindow) -> bool {
    unsafe { GetForegroundWindow() }.0 as isize == target.hwnd
}

fn type_in_editor(uia: &Uia, target: &MeetingWindow, editor: &IUIAutomationElement, message: &str, cancel: &Cancel) -> Result<bool> {
    if !target.focus() || !foreground_is(target) {
        return Ok(false);
    }
    unsafe { editor.SetFocus()? };
    let started = Instant::now();
    while !editor_has_focus(uia, editor) {
        check(cancel)?;
        if !foreground_is(target) || started.elapsed() >= Duration::from_millis(1200) {
            return Ok(false);
        }
        sleep(Duration::from_millis(50));
    }
    if read_editor(editor).as_deref() != Some("") || !foreground_is(target) {
        return Ok(false);
    }
    // Surrogate pairs go out as their two UTF-16 units, in order.
    let inputs: Vec<INPUT> = message
        .encode_utf16()
        .flat_map(|unit| [key(unit, false), key(unit, true)])
        .collect();
    check(cancel)?;
    if !foreground_is(target) || !editor_has_focus(uia, editor) {
        return Ok(false);
    }
    let sent = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
    Ok(sent as usize == inputs.len())
}

fn key(unit: u16, up: bool) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VIRTUAL_KEY(0),
                wScan: unit,
                dwFlags: if up { KEYEVENTF_UNICODE | KEYEVENTF_KEYUP } else { KEYEVENTF_UNICODE },
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

fn editor_has_focus(uia: &Uia, editor: &IUIAutomationElement) -> bool {
    let Ok(walker) = (unsafe { uia.automation.RawViewWalker() }) else { return false };
    let mut focused = unsafe { uia.automation.GetFocusedElement() }.ok();
    while let Some(element) = focused {
        if uia.same(editor, &element) {
            return true;
        }
        focused = unsafe { walker.GetParentElement(&element) }.ok();
    }
    false
}

struct ChatSnapshot {
    list_items: usize,
    message_matches: usize,
}

fn snapshot_chat(uia: &Uia, window: &IUIAutomationElement, message: &str) -> ChatSnapshot {
    let pane = find_chat_pane(uia, window);
    let mut items = count_list_items(uia, pane.as_ref().unwrap_or(window));
    if items == 0 && pane.is_some() {
        items = count_list_items(uia, window);
    }
    ChatSnapshot { list_items: items, message_matches: count_messages(uia, window, message) }
}

fn count_list_items(uia: &Uia, scope: &IUIAutomationElement) -> usize {
    let value = {
        let mut v = VARIANT::default();
        unsafe {
            let inner = &mut *v.Anonymous.Anonymous;
            inner.vt = windows::Win32::System::Variant::VT_I4;
            inner.Anonymous.lVal = UIA_ListItemControlTypeId.0;
        }
        v
    };
    let Ok(condition) = (unsafe { uia.automation.CreatePropertyCondition(UIA_ControlTypePropertyId, &value) }) else { return 0 };
    let Ok(found) = (unsafe { scope.FindAll(TreeScope_Descendants, &condition) }) else { return 0 };
    let count = unsafe { found.Length() }.unwrap_or(0);
    (0..count).filter_map(|i| unsafe { found.GetElement(i) }.ok()).filter(|item| !offscreen(item)).count()
}

fn count_messages(uia: &Uia, window: &IUIAutomationElement, message: &str) -> usize {
    uia.matches(window, &[message])
        .map(|items| {
            items
                .iter()
                .filter(|item| {
                    let kind = control_type(item);
                    !offscreen(item) && (kind == UIA_TextControlTypeId || kind == UIA_ListItemControlTypeId)
                })
                .count()
        })
        .unwrap_or(0)
}

/// Not cancellable: Send was already pressed, so the only honest answer is whether it went through.
fn wait_for_submission(uia: &Uia, window: &IUIAutomationElement, message: &str, previous: ChatSnapshot) -> ChatResult {
    let started = Instant::now();
    while started.elapsed() < Duration::from_secs(5) {
        if find_chat_editor(uia, window).and_then(|editor| read_editor(&editor)).as_deref() == Some("") {
            let current = snapshot_chat(uia, window, message);
            if current.list_items > previous.list_items || current.message_matches > previous.message_matches {
                return ChatResult::Submitted;
            }
        }
        sleep(Duration::from_millis(250));
    }
    ChatResult::Unconfirmed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn status_worker_reuses_thread_and_reports_closed_windows() {
        let (results, replies) = mpsc::channel();
        let worker = status_worker(move |generation, phase| {
            results.send((generation, phase, std::thread::current().id())).unwrap();
        });
        let closed = MeetingWindow { hwnd: 0, pid: 0 };
        let mut thread_id = None;
        for generation in [1, 2] {
            worker.send((generation, closed)).unwrap();
            let (id, phase, thread) = replies.recv_timeout(Duration::from_secs(5)).unwrap();
            assert_eq!((id, phase), (generation, Some(Phase::Ended)));
            assert_eq!(*thread_id.get_or_insert(thread), thread);
        }
    }
}
