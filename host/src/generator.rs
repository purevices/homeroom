//! A low-key Taglish attendance line for meeting chat, different every class:
//! optional greeting + a "present" line + optional thanks, with casing and punctuation
//! that drift the way a person types. Port of MessageGenerator.cs.

use crate::links::valid_chat_message;
use crate::schedule::SUBJECTS;
use chrono::{NaiveDateTime, Timelike};
use std::collections::HashSet;

pub const RECENT_LIMIT: usize = 20;

const MORNING: &[&str] = &[
    "gm", "gm po", "good morning", "good morning po", "morning po", "goodmorning po",
    "magandang umaga po", "magandang umaga", "g'morning po", "morning",
];
const AFTERNOON: &[&str] = &[
    "good afternoon", "good afternoon po", "magandang hapon po", "magandang hapon", "good aft po", "hapon po",
];
const ANYTIME: &[&str] = &["hello po", "hi po", "hello", "hi", "hellooo po"];

// {s} is replaced with how a student would type the subject.
const PRESENT: &[&str] = &[
    "present", "present po", "present po ako", "present na po", "present na", "here po", "here",
    "andito na po", "nandito na po ako", "nandito na po", "andito po", "present po, nakapasok na",
    "nakajoin na po, present", "joined na po, present", "present po, ready na", "present, ready na po",
    "present po sa {s}", "{s} - present po", "present po for {s}", "present for {s} po", "{s} present po",
    "attendance po: present", "ako po ay present", "present po ako for {s}", "here po for {s}",
];

fn subject_lines(subject: &str) -> &'static [&'static str] {
    match subject {
        "Filipino" => &["narito na po ako", "present po, handa na po", "magandang araw po, present po"],
        "English" => &["present and ready", "present, good to go", "here and ready po"],
        "Math" => &["present po, ready na sa math", "present, dala ko na calculator"],
        "Science" => &["present po, ready na sa science"],
        "Homeroom" => &["present po sa homeroom", "good day po, present"],
        _ => &[],
    }
}

fn spoken(subject: &str) -> &'static [&'static str] {
    match subject {
        "Homeroom" => &["homeroom", "Homeroom", "HR"],
        "English" => &["english", "English", "eng"],
        "Filipino" => &["filipino", "Filipino", "fil"],
        "MAPEH" => &["MAPEH", "mapeh"],
        "Math" => &["math", "Math"],
        "Values Education" => &["values", "Values", "VE", "ESP"],
        "ICT" => &["ICT", "ict"],
        "Science" => &["science", "Science", "sci"],
        "TLE" => &["TLE", "tle"],
        "AP" => &["AP", "ap", "araling panlipunan"],
        _ => &["class"],
    }
}

const THANKS: &[&str] = &["ty po", "thank you po", "salamat po", "thanks po", "tysm po", "salamat"];
const JOINERS: &[&str] = &[" ", " ", ", ", ", ", "! ", ". ", " - "];

fn pick<'a>(list: &[&'a str], rng: &mut fastrand::Rng) -> &'a str {
    list[rng.usize(..list.len())]
}

fn capitalize(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
        None => String::new(),
    }
}

pub fn compose(subject: &str, qatar_now: NaiveDateTime, rng: &mut fastrand::Rng) -> String {
    let names = spoken(subject);
    let mut lines: Vec<&str> = PRESENT.to_vec();
    let extra = subject_lines(subject);
    lines.extend_from_slice(extra);
    lines.extend_from_slice(extra);
    let core = pick(&lines, rng).replace("{s}", pick(names, rng));

    let mut text = String::new();
    if rng.f64() < 0.55 {
        let greetings = if rng.f64() < 0.2 {
            ANYTIME
        } else if qatar_now.hour() < 12 {
            MORNING
        } else {
            AFTERNOON
        };
        text.push_str(pick(greetings, rng));
        let joiner = pick(JOINERS, rng);
        text.push_str(joiner);
        let sentence_break = joiner == ". " || joiner == "! ";
        if sentence_break && rng.f64() < 0.6 {
            text.push_str(&capitalize(&core));
        } else {
            text.push_str(&core);
        }
    } else {
        text.push_str(&core);
    }

    if rng.f64() < 0.22 {
        text.push_str(if rng.f64() < 0.5 { ", " } else { " " });
        text.push_str(pick(THANKS, rng));
    }

    // A capital first letter about half the time, and "Present" with a capital P now and then.
    let mut message = text;
    if rng.f64() < 0.5 {
        message = capitalize(&message);
    }
    if rng.f64() < 0.2 {
        message = message.replace(" present", " Present");
    }
    let end = rng.f64();
    if end < 0.18 {
        message.push('.');
    } else if end < 0.26 {
        message.push('!');
    } else if end < 0.29 {
        message.push_str(" 🙏");
    }
    message
}

/// Two lines count as the same if only casing or punctuation differ.
pub fn key(message: &str) -> String {
    let kept: String = message
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == ' ')
        .flat_map(char::to_lowercase)
        .collect();
    kept.split(' ').filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" ")
}

/// A fresh line that does not repeat any of the recent ones.
pub fn next(subject: &str, qatar_now: NaiveDateTime, recent: &[String], rng: &mut fastrand::Rng) -> String {
    let seen: HashSet<String> = recent.iter().map(|line| key(line)).collect();
    let mut message = String::new();
    for _ in 0..60 {
        message = compose(subject, qatar_now, rng);
        if !seen.contains(&key(&message)) && valid_chat_message(&message) {
            return message;
        }
    }
    message
}

/// Several different sample lines, for the dashboard preview.
pub fn samples(qatar_now: NaiveDateTime, count: usize, rng: &mut fastrand::Rng) -> Vec<String> {
    let mut picked: Vec<String> = Vec::new();
    let mut index = 0;
    while picked.len() < count && index < count * 20 {
        let subject = SUBJECTS[rng.usize(..SUBJECTS.len())];
        let line = next(subject, qatar_now, &picked, rng);
        if !picked.iter().any(|other| key(other) == key(&line)) {
            picked.push(line);
        }
        index += 1;
    }
    picked
}

/// Records a sent line so the next few classes avoid it.
pub fn remember(recent: &[String], message: &str) -> Vec<String> {
    let mut list = recent.to_vec();
    list.push(message.to_string());
    if list.len() > RECENT_LIMIT {
        list.drain(..list.len() - RECENT_LIMIT);
    }
    list
}
