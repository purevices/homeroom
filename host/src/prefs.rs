//! preferences.json, shared with the C# host: PascalCase names, unknown fields kept as they are,
//! atomic save with a .bak copy, and the same recovery order (main, .bak, seed).

use crate::links::{valid, valid_chat_message};
use crate::schedule::{parse_time, Period, DEFAULT_CATCH_UP_MINUTES};
use crate::{generator, log};
use chrono::NaiveDate;
use serde::{Deserialize, Deserializer, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

fn null_default<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    D: Deserializer<'de>,
    T: Default + Deserialize<'de>,
{
    Ok(Option::<T>::deserialize(deserializer)?.unwrap_or_default())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChatMode {
    Off,
    DraftOnly,
    AutoSend,
}

impl ChatMode {
    pub fn name(self) -> &'static str {
        match self {
            ChatMode::Off => "Off",
            ChatMode::DraftOnly => "DraftOnly",
            ChatMode::AutoSend => "AutoSend",
        }
    }
    pub fn parse(value: &str) -> Option<ChatMode> {
        match value {
            "Off" => Some(ChatMode::Off),
            "DraftOnly" => Some(ChatMode::DraftOnly),
            "AutoSend" => Some(ChatMode::AutoSend),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
pub struct Preferences {
    #[serde(deserialize_with = "null_default")]
    pub auto_join: bool,
    #[serde(deserialize_with = "null_default")]
    pub auto_post: bool,
    #[serde(deserialize_with = "null_default")]
    pub draft_chat_only: bool,
    pub chat_message: Option<String>,
    #[serde(deserialize_with = "null_default")]
    pub subject_messages: BTreeMap<String, String>,
    pub message_style: Option<String>,
    #[serde(deserialize_with = "null_default")]
    pub recent_messages: Vec<String>,
    #[serde(deserialize_with = "null_default")]
    pub catch_up_minutes: i64,
    #[serde(deserialize_with = "null_default")]
    pub links: BTreeMap<String, String>,
    #[serde(deserialize_with = "null_default")]
    pub opened: Vec<String>,
    #[serde(deserialize_with = "null_default")]
    pub chat_attempts: Vec<String>,
    #[serde(deserialize_with = "null_default")]
    pub no_class_dates: Vec<String>,
    #[serde(deserialize_with = "null_default")]
    pub early_dismissal: BTreeMap<String, String>,
    /// Fields only the C# host uses (InterfaceFont, DesignRevision, ...), written back untouched.
    #[serde(flatten)]
    pub extra: serde_json::Map<String, serde_json::Value>,
}

impl Default for Preferences {
    fn default() -> Self {
        Preferences {
            auto_join: true,
            auto_post: false,
            draft_chat_only: false,
            chat_message: Some("present po".into()),
            subject_messages: BTreeMap::new(),
            message_style: Some("Generated".into()),
            recent_messages: Vec::new(),
            catch_up_minutes: DEFAULT_CATCH_UP_MINUTES,
            links: BTreeMap::new(),
            opened: Vec::new(),
            chat_attempts: Vec::new(),
            no_class_dates: Vec::new(),
            early_dismissal: BTreeMap::new(),
            extra: serde_json::Map::new(),
        }
    }
}

impl Preferences {
    pub fn chat_mode(&self) -> ChatMode {
        if self.draft_chat_only {
            ChatMode::DraftOnly
        } else if self.auto_post {
            ChatMode::AutoSend
        } else {
            ChatMode::Off
        }
    }

    pub fn set_chat_mode(&mut self, mode: ChatMode) {
        self.draft_chat_only = mode == ChatMode::DraftOnly;
        self.auto_post = mode == ChatMode::AutoSend;
    }

    pub fn chat_message(&self) -> &str {
        self.chat_message.as_deref().unwrap_or("present po")
    }

    pub fn generated_messages(&self) -> bool {
        self.message_style.as_deref() != Some("Custom")
    }

    pub fn message_for(&self, subject: &str) -> String {
        match self.subject_messages.get(subject) {
            Some(value) if valid_chat_message(value) => value.clone(),
            _ => self.chat_message().to_string(),
        }
    }

    pub fn link_for(&self, subject: &str) -> Option<&str> {
        self.links.get(subject).map(String::as_str).filter(|url| valid(url))
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "PascalCase", default)]
struct CalendarFile {
    #[serde(deserialize_with = "null_default")]
    no_class_dates: Vec<String>,
    #[serde(deserialize_with = "null_default")]
    early_dismissal: BTreeMap<String, String>,
}

pub struct Store {
    path: PathBuf,
    include_executable_calendar: bool,
}

fn read_text(file: &Path) -> io::Result<String> {
    let text = fs::read_to_string(file)?;
    Ok(text.trim_start_matches('\u{feff}').to_string())
}

impl Store {
    pub fn new(path: PathBuf, include_executable_calendar: bool) -> Self {
        Store { path, include_executable_calendar }
    }

    fn sibling(&self, suffix: &str) -> PathBuf {
        let mut name = self.path.as_os_str().to_owned();
        name.push(suffix);
        PathBuf::from(name)
    }

    pub fn load(&self, seed: &Path) -> Preferences {
        if let Some(mut saved) = self.try_read(&self.path) {
            normalize(&mut saved);
            self.merge_calendar(&mut saved);
            return saved;
        }
        let main_exists = self.path.exists();
        if main_exists {
            log::warn(format!("Preferences could not be read: {}", self.path.display()));
        }
        if let Some(mut saved) = self.try_read(&self.sibling(".bak")) {
            normalize(&mut saved);
            let cleared = !main_exists || quarantine(&self.path);
            if cleared {
                if let Err(error) = self.save(&saved) {
                    log::error("Restore preferences backup", error);
                }
            }
            self.merge_calendar(&mut saved);
            log::info("Recovered preferences from the .bak copy.");
            return saved;
        }
        if main_exists {
            quarantine(&self.path);
            log::warn("Preferences were corrupt; starting from the seed.");
        }
        let mut preferences = Preferences::default();
        if seed.exists() {
            match read_text(seed).map(|text| serde_json::from_str::<BTreeMap<String, String>>(&text)) {
                Ok(Ok(links)) => preferences.links = links,
                Ok(Err(error)) => log::error("Read meeting link seed", error),
                Err(error) => log::error("Read meeting link seed", error),
            }
        }
        self.merge_calendar(&mut preferences);
        preferences
    }

    pub fn save(&self, preferences: &Preferences) -> io::Result<()> {
        if let Some(folder) = self.path.parent() {
            fs::create_dir_all(folder)?;
        }
        let temporary = self.sibling(".tmp");
        let result = (|| {
            let json = serde_json::to_string(preferences).map_err(io::Error::other)?;
            fs::write(&temporary, json)?;
            if self.path.exists() {
                crate::paths::replace_file(&self.path, &temporary, &self.sibling(".bak"))
            } else {
                fs::rename(&temporary, &self.path)
            }
        })();
        if temporary.exists() {
            let _ = fs::remove_file(&temporary);
        }
        result
    }

    /// Remembers that a class was opened, so a restart does not open it twice.
    pub fn record(&self, preferences: &mut Preferences, period: &Period) -> io::Result<()> {
        let key = period.key();
        if preferences.opened.contains(&key) {
            return Ok(());
        }
        let previous = preferences.opened.clone();
        preferences.opened.push(key);
        let excess = preferences.opened.len().saturating_sub(64);
        preferences.opened.drain(..excess);
        self.save(preferences).inspect_err(|_| preferences.opened = previous)
    }

    /// Reserves the one chat attempt a class gets. False if it was already used.
    pub fn reserve_chat_attempt(&self, preferences: &mut Preferences, period: &Period) -> io::Result<bool> {
        let key = period.key();
        if preferences.chat_attempts.contains(&key) {
            return Ok(false);
        }
        let previous = preferences.chat_attempts.clone();
        preferences.chat_attempts.push(key);
        let excess = preferences.chat_attempts.len().saturating_sub(64);
        preferences.chat_attempts.drain(..excess);
        self.save(preferences).inspect_err(|_| preferences.chat_attempts = previous)?;
        Ok(true)
    }

    fn try_read(&self, file: &Path) -> Option<Preferences> {
        if !file.exists() {
            return None;
        }
        match read_text(file).map(|text| serde_json::from_str::<Option<Preferences>>(&text)) {
            Ok(Ok(found)) => found,
            Ok(Err(error)) => {
                log::error(format!("Read preferences {}", file.display()), error);
                None
            }
            Err(error) => {
                log::error(format!("Read preferences {}", file.display()), error);
                None
            }
        }
    }

    fn merge_calendar(&self, preferences: &mut Preferences) {
        let folder = self.path.parent().map(Path::to_path_buf).unwrap_or_default();
        let mut calendar_path = folder.join("calendar.local.json");
        if !calendar_path.exists() && self.include_executable_calendar {
            let beside = crate::paths::exe_dir().join("calendar.local.json");
            if beside.exists() {
                calendar_path = beside;
            }
        }
        if !calendar_path.exists() {
            return;
        }
        match read_text(&calendar_path).map(|text| serde_json::from_str::<CalendarFile>(&text)) {
            Ok(Ok(calendar)) => {
                let mut dates = preferences.no_class_dates.clone();
                dates.extend(calendar.no_class_dates);
                preferences.no_class_dates = normalize_dates(dates);
                for (date, time) in normalize_times(calendar.early_dismissal) {
                    preferences.early_dismissal.insert(date, time);
                }
                log::info(format!("Loaded calendar overrides from {}", calendar_path.display()));
            }
            Ok(Err(error)) => log::error("Read calendar.local.json", error),
            Err(error) => log::error("Read calendar.local.json", error),
        }
    }
}

fn quarantine(file: &Path) -> bool {
    if !file.exists() {
        return true;
    }
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S-%3f");
    let mut target = file.as_os_str().to_owned();
    target.push(format!(".corrupt-{stamp}.json"));
    match fs::rename(file, &target) {
        Ok(()) => {
            log::warn(format!("Quarantined unreadable preferences as {}", PathBuf::from(&target).display()));
            true
        }
        Err(error) => {
            log::error("Quarantine preferences", error);
            false
        }
    }
}

fn valid_date(value: &str) -> bool {
    NaiveDate::parse_from_str(value.trim(), "%Y-%m-%d").is_ok()
}

fn normalize_dates(values: Vec<String>) -> Vec<String> {
    let mut dates: Vec<String> = values.iter().filter(|v| valid_date(v)).map(|v| v.trim().to_string()).collect();
    dates.sort();
    dates.dedup();
    dates
}

fn normalize_times(values: BTreeMap<String, String>) -> BTreeMap<String, String> {
    values
        .into_iter()
        .filter(|(date, _)| valid_date(date))
        .filter_map(|(date, time)| parse_time(&time).map(|t| (date.trim().to_string(), t.format("%H:%M").to_string())))
        .collect()
}

pub fn normalize(saved: &mut Preferences) {
    if saved.message_style.as_deref() != Some("Custom") {
        saved.message_style = Some("Generated".into());
    }
    let recent: Vec<String> = saved.recent_messages.drain(..).filter(|m| valid_chat_message(m)).collect();
    let skip = recent.len().saturating_sub(generator::RECENT_LIMIT);
    saved.recent_messages = recent[skip..].to_vec();
    saved.no_class_dates = normalize_dates(std::mem::take(&mut saved.no_class_dates));
    saved.early_dismissal = normalize_times(std::mem::take(&mut saved.early_dismissal));
    if !(1..=60).contains(&saved.catch_up_minutes) {
        saved.catch_up_minutes = DEFAULT_CATCH_UP_MINUTES;
    }
    if !saved.chat_message.as_deref().is_some_and(valid_chat_message) {
        saved.set_chat_mode(ChatMode::Off);
        saved.chat_message = Some("present po".into());
    }
}
