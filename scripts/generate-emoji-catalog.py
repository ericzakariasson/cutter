#!/usr/bin/env python3
"""
Generates Cutter's bundled MIT / Unicode-3.0 compatible emoji catalog from:
  1. Unicode 16.0 emoji-test.txt (Unicode-3.0 License)
  2. Unicode CLDR English annotations & derived annotations (Unicode-3.0 License)
  3. GitHub gemoji shortcodes db/emoji.json (MIT License)
  4. Curated colloquial/vibe/developer tags and commonality tiers (MIT License)

Usage:
  python3 scripts/generate-emoji-catalog.py
"""

from __future__ import annotations

import json
import os
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

EMOJI_TEST_URL = "https://unicode.org/Public/emoji/16.0/emoji-test.txt"
CLDR_ANNOTATIONS_URL = "https://raw.githubusercontent.com/unicode-org/cldr/main/common/annotations/en.xml"
CLDR_DERIVED_URL = "https://raw.githubusercontent.com/unicode-org/cldr/main/common/annotationsDerived/en.xml"
GEMOJI_URL = "https://raw.githubusercontent.com/github/gemoji/master/db/emoji.json"

SKIN_TONES = ("\U0001F3FB", "\U0001F3FC", "\U0001F3FD", "\U0001F3FE", "\U0001F3FF")
VS16 = "\uFE0F"
ZWJ = "\u200D"

GROUP_MAP = {
    "Smileys & Emotion": 0,
    "People & Body": 1,
    "Animals & Nature": 2,
    "Food & Drink": 3,
    "Travel & Places": 4,
    "Activities": 5,
    "Objects": 6,
    "Symbols": 7,
    "Flags": 8,
}

# Curated colloquial, chat, and developer vibe phrases.
# Earlier tags in each list receive slightly stronger primary lexical weighting.
VIBES: dict[str, list[str]] = {
    # Smileys & emotions
    "😀": ["happy", "cheerful", "joy", "smile"],
    "😃": ["happy", "excited", "glad", "joy"],
    "😄": ["happy", "joy", "laugh", "cheerful"],
    "😁": ["grin", "happy", "cheesy", "excited"],
    "😆": ["lol", "haha", "laugh", "funny"],
    "😅": ["phew", "awkward", "nervous", "relieved", "sweating", "close call"],
    "🤣": ["lmao", "hilarious", "lol", "funny", "dying laughing"],
    "😂": ["lol", "funny", "hilarious", "crying laughing", "haha"],
    "🙂": ["fine", "okay", "passive aggressive", "polite"],
    "🙃": ["sarcasm", "ironic", "awkward", "silly", "this is fine"],
    "🫠": ["awkward", "cringe", "embarrassed", "overwhelmed", "melting", "hot"],
    "😉": ["flirt", "joke", "sly", "hint", "wink"],
    "😊": ["warm", "sweet", "happy", "thankful", "blush", "wholesome"],
    "😇": ["innocent", "angel", "blessed", "pure", "good"],
    "🥰": ["love", "adore", "wholesome", "affection", "sweet"],
    "😍": ["love", "adore", "obsessed", "amazing", "heart eyes"],
    "🤩": ["amazed", "impressed", "wow", "excited", "starstruck"],
    "😘": ["love", "kiss", "affection", "muah"],
    "😋": ["tasty", "yummy", "delicious", "hungry"],
    "😜": ["silly", "playful", "goofy", "joke"],
    "🤪": ["crazy", "wild", "unhinged", "goofy"],
    "🤑": ["money", "rich", "cash", "payday", "profit"],
    "🤗": ["hug", "warm", "welcome", "support"],
    "🤭": ["oops", "giggle", "secret", "shy", "whoops"],
    "🤫": ["secret", "hush", "quiet", "silent", "shh"],
    "🤔": ["thinking", "hmm", "wonder", "curious", "ponder", "skeptical", "question"],
    "🫡": ["salute", "respect", "on it", "aye", "understood", "roger", "yes sir"],
    "🤐": ["secret", "quiet", "mum", "lips sealed"],
    "🤨": ["suspicious", "doubt", "skeptical", "huh", "really"],
    "😐": ["awkward", "blank", "unimpressed", "deadpan", "bruh"],
    "😑": ["annoyed", "done", "bruh", "unimpressed", "over it"],
    "😶": ["speechless", "awkward", "silence", "no comment"],
    "😏": ["smirk", "sly", "smug", "sneaky", "smooth"],
    "😒": ["side eye", "annoyed", "meh", "unamused"],
    "🙄": ["eyeroll", "annoyed", "sarcasm", "whatever", "ugh"],
    "😬": ["awkward", "yikes", "cringe", "oof", "nervous", "uncomfortable"],
    "😮‍💨": ["sigh", "phew", "relieved", "exhausted", "tired"],
    "😌": ["calm", "peaceful", "relieved", "phew", "zen"],
    "😔": ["sad", "down", "sorry", "disappointed", "bummer"],
    "😪": ["sleepy", "tired", "exhausted"],
    "😴": ["sleep", "tired", "nap", "boring", "bedtime"],
    "🤒": ["sick", "fever", "unwell", "ill"],
    "🤢": ["gross", "sick", "disgust", "nauseous"],
    "🤮": ["gross", "disgusting", "puke", "yuck"],
    "🥵": ["hot", "sweating", "burning", "spicy", "exhausted"],
    "🥶": ["cold", "freezing", "chilly", "frozen"],
    "🥴": ["drunk", "woozy", "awkward", "dizzy", "weird"],
    "😵": ["overwhelmed", "dead", "crashed", "dizzy"],
    "🤯": ["mind blown", "blown away", "amazed", "woah", "shocked", "insane"],
    "🤠": ["yeehaw", "cowboy", "howdy", "western"],
    "🥳": ["party", "celebrate", "congrats", "woohoo", "friday", "birthday", "friday vibes"],
    "🥸": ["sneaky", "incognito", "disguise", "undercover"],
    "😎": ["cool", "chill", "friday vibes", "friday", "vibes", "awesome", "boss", "smooth"],
    "🤓": ["nerd", "smart", "coding", "actually", "geek"],
    "🧐": ["inspect", "investigate", "thinking", "hmm", "review", "curious"],
    "😕": ["confused", "unsure", "puzzled", "huh"],
    "🫤": ["awkward", "meh", "skeptical", "unsure", "unimpressed"],
    "😟": ["worried", "anxious", "concerned", "nervous"],
    "🙁": ["sad", "bummer", "disappointed", "frown"],
    "😮": ["surprised", "whoa", "gasp", "oh"],
    "😲": ["amazed", "wow", "mind blown", "shocked"],
    "😳": ["awkward", "embarrassed", "blush", "shy", "caught"],
    "🥺": ["please", "cute", "sad", "begging", "puppy eyes"],
    "🥹": ["touched", "grateful", "thank you", "emotional", "proud", "wholesome"],
    "😨": ["scared", "anxious", "panic", "fear"],
    "😰": ["nervous", "stressed", "panic", "awkward", "sweating"],
    "😥": ["sad", "phew", "disappointed", "relieved"],
    "😢": ["sad", "cry", "upset", "bummer", "tear"],
    "😭": ["sad", "crying", "devastated", "sob", "upset", "bawling"],
    "😱": ["panic", "omg", "terrified", "scream", "horror"],
    "😖": ["frustrated", "ugh", "struggle"],
    "😣": ["struggle", "frustrated", "persevere"],
    "😞": ["sad", "disappointed", "sorry", "down"],
    "😓": ["stressed", "hard work", "awkward", "sweat"],
    "😩": ["burnout", "exhausted", "tired", "ugh", "weary"],
    "😫": ["burnout", "exhausted", "tired", "done", "overwhelmed"],
    "😤": ["frustrated", "angry", "determined", "huff"],
    "😡": ["angry", "furious", "mad", "rage", "annoyed"],
    "😠": ["angry", "mad", "upset", "annoyed"],
    "🤬": ["angry", "swearing", "rage", "furious", "cursing"],
    "😈": ["mischievous", "sneaky", "evil", "devil"],
    "💀": ["dead", "rip", "hilarious", "oof", "dying"],
    "💩": ["poop", "crap", "bad", "broken", "bug"],
    "🤡": ["clown", "foolish", "silly", "joke"],
    "👻": ["ghost", "spooky", "halloween", "vanish", "ghosted"],
    "👽": ["alien", "space", "weird"],
    "🤖": ["robot", "ai", "bot", "automation", "agent"],

    # Hearts & comic symbols
    "❤️": ["love", "heart", "like", "appreciate", "thank you"],
    "🧡": ["love", "warm", "heart"],
    "💛": ["love", "friendship", "heart"],
    "💚": ["love", "green", "healthy", "heart"],
    "💙": ["love", "trust", "heart"],
    "💜": ["love", "heart"],
    "🖤": ["love", "dark", "heart"],
    "🤍": ["love", "pure", "heart"],
    "💔": ["broken", "heartbreak", "sad", "shattered", "failed"],
    "❤️‍🔥": ["fire", "passion", "lit", "love", "awesome"],
    "❤️‍🩹": ["healing", "fixing", "recovery", "mending", "better"],
    "💯": ["perfect", "100", "agree", "approved", "facts", "absolutely", "lgtm"],
    "💥": ["boom", "crash", "mind blown", "broken", "impact", "explosion"],
    "💫": ["sparkle", "magic", "dizzy", "star"],
    "💨": ["fast", "speed", "quick", "zoom", "dash", "whoosh"],
    "💬": ["chat", "comment", "message", "talk", "discuss"],
    "💭": ["thinking", "idea", "thought", "wonder", "dream"],
    "💤": ["sleep", "tired", "nap", "zzz"],

    # Gestures & people
    "👋": ["hello", "hi", "bye", "hey", "wave", "welcome"],
    "✋": ["stop", "wait", "high five", "hand"],
    "👌": ["ok", "perfect", "approved", "lgtm", "chef kiss", "nice", "good"],
    "🤌": ["chef kiss", "perfection", "italian", "exquisite", "sarcastic"],
    "✌️": ["peace", "chill", "friday", "bye", "victory"],
    "🤞": ["luck", "hope", "fingers crossed", "wish"],
    "🫰": ["money", "expensive", "cash", "finger heart"],
    "🤘": ["rock on", "party", "friday", "awesome", "metal"],
    "🤙": ["chill", "vibes", "friday vibes", "hang loose", "cool"],
    "👍": ["thumbs up", "approved", "lgtm", "yes", "agree", "good", "ok", "nice", "+1"],
    "👎": ["thumbs down", "no", "reject", "bad", "disagree", "-1"],
    "👊": ["fist bump", "bro", "respect", "punch"],
    "👏": ["clap", "applause", "bravo", "congrats", "celebrate", "well done"],
    "🙌": ["celebrate", "yay", "woohoo", "hooray", "praise", "friday", "friday vibes"],
    "🫶": ["thank you", "appreciate", "love", "grateful", "wholesome"],
    "🤝": ["handshake", "deal", "approved", "agreed", "partner", "welcome"],
    "🙏": ["thank you", "thanks", "please", "grateful", "appreciate", "pray", "bless"],
    "✍️": ["writing", "note", "docs", "sign", "taking notes"],
    "💪": ["strong", "power", "you got this", "workout", "flex"],
    "🧠": ["brain", "thinking", "smart", "idea", "genius", "mind"],
    "👀": ["eyes", "looking", "watching", "review", "curious", "peek", "sneaky"],
    "🤷": ["shrug", "idk", "whatever", "awkward", "dunno"],
    "🤦": ["facepalm", "oof", "mistake", "awkward", "smh", "dumb"],
    "💃": ["dance", "friday vibes", "friday", "party", "celebrate", "vibes"],
    "🕺": ["dance", "friday vibes", "friday", "party", "celebrate", "disco", "vibes"],
    "🏃": ["fast", "sprint", "running", "hurry", "quick"],
    "🧑‍💻": ["coding", "developer", "programming", "debugging", "engineer", "fixing a bug"],
    "🕵️": ["detective", "investigate", "debugging", "inspect", "search", "sneaky"],

    # Animals & nature
    "🦄": ["unicorn", "magic", "startup", "rare"],
    "🐝": ["busy", "bee", "buzz"],
    "🐛": ["bug", "fixing a bug", "software bug", "issue", "defect", "debugging", "broken"],
    "🐞": ["bug", "fixing a bug", "debugging", "ladybug"],
    "🪲": ["bug", "fixing a bug", "software bug", "beetle"],
    "🐢": ["slow", "steady", "turtle"],
    "🐍": ["python", "snake", "sneaky"],
    "🦆": ["rubber duck", "debugging", "duck"],
    "🦊": ["fox", "clever", "sneaky"],
    "🌱": ["growth", "new", "start", "seedling", "green"],
    "🍀": ["luck", "lucky", "clover"],
    "☀️": ["sun", "sunny", "bright", "morning", "friday", "happy"],
    "⭐": ["star", "favorite", "rating", "awesome"],
    "🌟": ["star", "awesome", "shine", "glow"],
    "✨": ["sparkles", "magic", "clean", "new", "shiny", "polish", "ai", "vibes"],
    "⚡": ["fast", "speed", "quick", "instant", "lightning", "energy", "power", "performance", "zap"],
    "🔥": ["fire", "lit", "hot", "awesome", "burn", "trending", "urgent", "incident"],
    "🌈": ["rainbow", "pride", "colorful", "hope"],
    "☁️": ["cloud", "server", "deploy"],
    "🌧️": ["rain", "sad", "gloomy", "storm"],
    "❄️": ["cold", "snow", "freeze", "chill"],
    "🌊": ["wave", "ocean", "beach", "vibes", "surf"],

    # Food & drink
    "☕": ["caffeine", "coffee", "espresso", "latte", "morning", "wake up", "energy"],
    "🍵": ["caffeine", "tea", "matcha", "green tea", "calm"],
    "🧋": ["boba", "bubble tea", "caffeine", "drink"],
    "🥤": ["iced coffee", "soda", "caffeine", "drink"],
    "🍺": ["beer", "friday", "friday vibes", "cheers", "happy hour", "weekend"],
    "🍻": ["cheers", "friday vibes", "friday", "celebrate", "happy hour", "weekend", "beer"],
    "🥂": ["cheers", "celebrate", "toast", "champagne", "friday vibes", "congrats"],
    "🍾": ["celebrate", "champagne", "party", "launch", "ship it", "congrats"],
    "🍷": ["wine", "friday", "friday vibes", "relax", "dinner"],
    "🍸": ["cocktail", "friday vibes", "friday", "party", "happy hour", "vibes"],
    "🍹": ["friday vibes", "vacation", "vibes", "friday", "summer", "tropical"],
    "🍕": ["pizza", "party", "friday", "food", "lunch"],
    "🎂": ["birthday", "celebrate", "party", "cake"],
    "🌶️": ["spicy", "hot take", "fire", "hot"],

    # Travel & transport
    "🚀": ["ship it", "rocket", "launch", "deploy", "fast", "speed", "ship", "growth", "moon"],
    "🚢": ["ship", "ship it", "deploy", "release", "launch"],
    "⛵": ["ship", "sail", "vacation", "chill"],
    "✈️": ["airplane", "travel", "flight", "trip", "fast"],
    "🏎️": ["fast", "speed", "racing", "zoom", "f1"],
    "🚄": ["fast", "speed", "quick", "train"],
    "🏝️": ["vacation", "ooo", "friday vibes", "beach", "relax"],
    "🧭": ["compass", "direction", "explore", "guide"],

    # Activities & celebration
    "🎉": ["celebrate", "party", "congrats", "tada", "hooray", "ship it", "launch", "friday vibes", "woohoo"],
    "🎊": ["celebrate", "confetti", "party", "congrats", "launch"],
    "🎈": ["party", "celebrate", "birthday", "balloon"],
    "🎁": ["gift", "present", "celebrate", "reward", "bonus"],
    "🏆": ["trophy", "win", "winner", "champion", "award", "celebrate", "success"],
    "🥇": ["winner", "first", "gold", "best", "top"],
    "🎯": ["target", "bullseye", "goal", "nailed it", "spot on", "accurate", "focus"],
    "🎮": ["gaming", "game", "play", "weekend"],
    "🎵": ["music", "vibes", "song", "jam"],
    "🎶": ["music", "vibes", "friday vibes", "friday", "party", "song"],
    "🪩": ["disco", "friday vibes", "friday", "party", "vibes", "celebrate"],
    "🎨": ["design", "art", "creative", "ui"],
    "🎬": ["demo", "video", "action", "movie"],

    # Objects, tools, money, tech
    "💻": ["laptop", "code", "coding", "work", "dev", "computer"],
    "⌨️": ["keyboard", "typing", "shortcut", "code"],
    "🔋": ["battery", "energy", "power", "charged", "caffeine"],
    "🪫": ["burnout", "low battery", "tired", "drained", "exhausted"],
    "💡": ["idea", "thinking", "insight", "lightbulb", "smart", "tip", "brainstorm"],
    "🔍": ["search", "find", "inspect", "investigate", "debug", "fixing a bug"],
    "🔬": ["investigate", "debug", "analyze", "deep dive", "microscope"],
    "🔧": ["fixing a bug", "fix", "fixing", "wrench", "repair", "config", "maintenance"],
    "🔨": ["hammer", "build", "fix", "break"],
    "🛠️": ["fixing a bug", "fix", "fixing", "repair", "build", "debugging", "tools", "maintenance"],
    "🪛": ["fix", "fixing", "repair", "tweak", "screwdriver"],
    "⚙️": ["settings", "config", "gear", "system", "build"],
    "🧪": ["test", "experiment", "beta", "qa", "lab"],
    "🩹": ["hotfix", "patch", "fix", "fixing a bug", "workaround", "broken"],
    "🧯": ["hotfix", "incident", "put out fire", "fix", "fire"],
    "🧹": ["cleanup", "refactor", "tidy", "clean", "broom"],
    "🗑️": ["delete", "trash", "remove", "garbage", "broken"],
    "📦": ["ship it", "package", "release", "deliver", "bundle", "deploy", "ship"],
    "📝": ["note", "memo", "docs", "write", "todo"],
    "📋": ["clipboard", "copy", "paste", "list"],
    "📌": ["pin", "important", "save"],
    "📅": ["calendar", "schedule", "meeting", "friday", "deadline"],
    "⏰": ["alarm", "deadline", "urgent", "morning", "wake up", "time"],
    "⏱️": ["fast", "benchmark", "latency", "speed", "timer", "stopwatch"],
    "⏳": ["wait", "loading", "slow", "pending", "hourglass"],
    "🔒": ["lock", "security", "private", "secret"],
    "🔑": ["key", "secret", "auth", "access", "important"],
    "💰": ["money", "cash", "rich", "revenue", "price", "budget", "payday"],
    "💵": ["money", "cash", "dollar", "bill", "price", "cost"],
    "💸": ["money", "spending", "expensive", "burn", "cash", "pay"],
    "💳": ["money", "credit card", "pay", "billing", "purchase"],
    "🪙": ["money", "coin", "price", "gold", "crypto"],
    "💎": ["gem", "diamond", "valuable", "money", "rare", "quality"],
    "📈": ["growth", "stonks", "metrics", "revenue", "money", "up", "chart"],
    "📉": ["drop", "down", "loss", "crash", "chart"],
    "🔔": ["notification", "alert", "ping", "bell"],
    "📣": ["announce", "launch", "broadcast", "megaphone"],
    "💣": ["bomb", "broken", "crash", "danger", "bug"],

    # Symbols & status
    "✅": ["approved", "done", "lgtm", "check", "pass", "verified", "yes", "ok", "green"],
    "☑️": ["approved", "done", "checked", "todo", "check"],
    "✔️": ["approved", "done", "check", "yes", "ok"],
    "🆗": ["ok", "approved", "lgtm", "good", "fine"],
    "🆕": ["new", "fresh", "launch"],
    "🆒": ["cool", "nice", "awesome"],
    "❌": ["no", "wrong", "fail", "broken", "error", "rejected", "cancel", "x"],
    "🚫": ["blocked", "no", "banned", "forbidden", "stop", "prohibited"],
    "⛔": ["blocked", "stop", "no entry"],
    "⚠️": ["warning", "caution", "alert", "broken", "issue", "danger"],
    "🚨": ["alert", "urgent", "incident", "emergency", "broken", "fire", "siren"],
    "🛑": ["stop", "halt", "block", "wait"],
    "❓": ["question", "huh", "confused", "why", "thinking"],
    "❗": ["important", "urgent", "alert", "exclamation"],
    "‼️": ["urgent", "omg", "important"],
    "⁉️": ["what", "confused", "shock"],
    "♻️": ["refactor", "recycle", "reuse", "green"],
    "🔄": ["refresh", "reload", "sync", "retry"],
    "🟢": ["online", "pass", "go", "healthy", "approved", "green"],
    "🟡": ["warning", "pending", "caution", "yellow"],
    "🔴": ["error", "fail", "broken", "offline", "stop", "red"],
    "🚩": ["red flag", "warning", "danger", "issue"],
    "🏁": ["finish", "done", "fast", "race", "shipped"],
    "🔗": ["link", "url", "connect", "chain"],
    "⛓️‍💥": ["broken", "disconnect", "unlink", "break"],
    "🔖": ["bookmark", "save", "read later"],
    "ℹ️": ["info", "help", "docs", "information"],
}

# Popularity tiers (3 = iconic everyday/chat emojis, 2 = common, 1 = frequent).
# Acts as a gentle tie-breaker so canonical emojis lead when scores are close.
TIER_3 = {
    "🎉", "🚀", "🤯", "☕", "😬", "🐛", "🔧", "🛠️", "🔥", "👍", "✅", "❤️",
    "😂", "🤣", "😅", "😊", "😍", "🥳", "😎", "🤔", "👀", "🙏", "👏", "🙌",
    "💯", "⚡", "💰", "💸", "😢", "😭", "💔", "🫠", "🫡", "🫶", "💀", "✨",
    "📦", "🚢", "👌", "🤌", "🍻", "🥂", "💡", "🧠", "⚠️", "❌", "🚨", "🎯",
    "🏆", "👋", "🤝", "💪", "🤷", "🤦", "🙄", "😴", "😩", "😡", "😱", "🥹",
    "❤️‍🔥", "📈", "📉", "🔍", "🧪", "🩹", "🧹", "📌", "📝", "⏰", "⏳", "🔒",
}

TIER_2 = {
    "😀", "😃", "😄", "😁", "😆", "🙂", "🙃", "😉", "😇", "🥰", "🤩", "😘",
    "😋", "😜", "🤪", "🤑", "🤗", "🤭", "🤫", "🤐", "🤨", "😐", "😑", "😶",
    "😏", "😒", "😮‍💨", "😌", "😔", "😪", "🤒", "🤢", "🤮", "🥵", "🥶", "🥴",
    "😵", "🤠", "🥸", "🤓", "🧐", "😕", "🫤", "😟", "🙁", "😮", "😲", "😳",
    "🥺", "😨", "😰", "😥", "😖", "😣", "😞", "😓", "😫", "😤", "😠", "🤬",
    "😈", "💩", "🤡", "👻", "👽", "🤖", "🧡", "💛", "💚", "💙", "💜", "🖤",
    "🤍", "❤️‍🩹", "💕", "💖", "💥", "💫", "💨", "💬", "💭", "💤", "✋", "✌️",
    "🤞", "🫰", "🤟", "🤘", "🤙", "👈", "👉", "👆", "👇", "👎", "✊", "👊",
    "✍️", "💃", "🕺", "🏃", "🧑‍💻", "🕵️", "🐶", "🐱", "🦊", "🐻", "🦁", "🦄",
    "🐝", "🦋", "🐞", "🪲", "🐢", "🐍", "🐙", "🦆", "🐸", "🌸", "🌹", "🌻",
    "🌱", "🍀", "☀️", "🌙", "⭐", "🌟", "🌈", "☁️", "🌧️", "❄️", "🌊", "🍵",
    "🧋", "🥤", "🍺", "🍾", "🍷", "🍸", "🍹", "🍕", "🍔", "🌮", "🍣", "🍜",
    "🍩", "🍪", "🎂", "🍰", "🌶️", "🥑", "🍎", "⛵", "✈️", "🚗", "🏎️", "🚄",
    "🚲", "🏠", "🏢", "🏝️", "🗺️", "🧭", "🎊", "🎈", "🎁", "🥇", "🎮", "🎵",
    "🎶", "🪩", "🎨", "🎬", "💻", "🖥️", "⌨️", "📱", "🔋", "🪫", "🔌", "🔦",
    "🔬", "🔨", "🪛", "⚙️", "💊", "🧯", "🗑️", "📬", "📋", "📎", "📅", "⏱️",
    "🔑", "💵", "💳", "🪙", "💎", "🔔", "📣", "💣", "☑️", "✔️", "🆗", "🆕",
    "🆒", "🚫", "⛔", "🛑", "❓", "❗", "‼️", "⁉️", "♻️", "🔄", "➡️", "⬆️",
    "⬇️", "🟢", "🟡", "🔴", "🚩", "🏁", "🔗", "⛓️‍💥", "🏷️", "🔖", "ℹ️",
}


def fetch_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "Cutter-EmojiCatalogGenerator/1.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read().decode("utf-8")


def strip_vs16(s: str) -> str:
    return s.replace(VS16, "")


def has_skin_tone(s: str) -> bool:
    return any(t in s for t in SKIN_TONES)


def apply_single_skin_tone(base: str, tone: str) -> str:
    """Applies a single Fitzpatrick skin-tone modifier per UTS #51."""
    if not base:
        return base
    if ZWJ in base:
        first = base[0]
        rest = base[1:]
        if rest.startswith(VS16):
            rest = rest[1:]
        return first + tone + rest
    if base.endswith(VS16):
        return base[:-1] + tone
    return base + tone


def parse_emoji_test(text: str) -> tuple[list[tuple[str, int, str]], set[str]]:
    """Returns (base_entries[(char, group_id, fallback_name)], all_fully_qualified_set)."""
    group_id = 0
    base_entries: list[tuple[str, int, str]] = []
    all_fq: set[str] = set()

    for line in text.splitlines():
        if line.startswith("# group:"):
            gname = line.split(":", 1)[1].strip()
            if gname in GROUP_MAP:
                group_id = GROUP_MAP[gname]
            continue
        if not line or line.startswith("#"):
            continue
        if "; fully-qualified" not in line:
            continue
        lhs, rhs = line.split(";", 1)
        cps = [int(cp, 16) for cp in lhs.strip().split()]
        char = "".join(chr(cp) for cp in cps)
        all_fq.add(char)

        # Exclude Component group (skin tone swatches, hair components)
        if any(0x1F3FB <= cp <= 0x1F3FF or 0x1F9B0 <= cp <= 0x1F9B3 for cp in cps):
            continue
        if has_skin_tone(char):
            continue

        # Extract Unicode fallback name after "# <emoji> E<ver> <name>"
        m = re.search(r"#\s+\S+\s+E\d+\.\d+\s+(.+)$", rhs)
        fallback_name = m.group(1).strip().lower() if m else ""
        base_entries.append((char, group_id, fallback_name))

    return base_entries, all_fq


def parse_cldr_annotations(xml_text: str, names: dict[str, str], keywords: dict[str, list[str]]) -> None:
    root = ET.fromstring(xml_text)
    for ann in root.findall(".//annotation"):
        cp = ann.attrib.get("cp", "")
        text = (ann.text or "").strip()
        if not cp or not text:
            continue
        key = strip_vs16(cp)
        if ann.attrib.get("type") == "tts":
            names.setdefault(key, text.lower())
        else:
            kws = [k.strip().lower() for k in text.split("|") if k.strip()]
            existing = keywords.setdefault(key, [])
            for k in kws:
                if k not in existing:
                    existing.append(k)


def parse_gemoji(json_text: str) -> dict[str, list[str]]:
    raw = json.loads(json_text)
    shortcodes: dict[str, list[str]] = {}
    for row in raw:
        emoji = row.get("emoji")
        aliases = row.get("aliases") or []
        if not emoji or not aliases:
            continue
        key = strip_vs16(emoji)
        dst = shortcodes.setdefault(key, [])
        for a in aliases:
            a = a.strip().lower()
            if a and a not in dst:
                dst.append(a)
    return shortcodes


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    out_path = repo_root / "Sources" / "CutterCore" / "Resources" / "emoji-catalog.json"
    out_path.parent.mkdir(parents=True, exist_ok=True)

    print("Fetching Unicode 16.0 emoji-test.txt...", file=sys.stderr)
    emoji_test_text = fetch_text(EMOJI_TEST_URL)
    base_entries, all_fq = parse_emoji_test(emoji_test_text)

    print("Fetching Unicode CLDR English annotations...", file=sys.stderr)
    cldr_names: dict[str, str] = {}
    cldr_keywords: dict[str, list[str]] = {}
    parse_cldr_annotations(fetch_text(CLDR_ANNOTATIONS_URL), cldr_names, cldr_keywords)
    parse_cldr_annotations(fetch_text(CLDR_DERIVED_URL), cldr_names, cldr_keywords)

    print("Fetching MIT gemoji shortcodes...", file=sys.stderr)
    shortcodes_map = parse_gemoji(fetch_text(GEMOJI_URL))

    # Index VIBES and TIER sets by VS16-stripped key for resilient matching
    vibes_by_key = {strip_vs16(k): v for k, v in VIBES.items()}
    tier3_keys = {strip_vs16(k) for k in TIER_3}
    tier2_keys = {strip_vs16(k) for k in TIER_2}

    items = []
    seen_chars: set[str] = set()
    skin_tone_count = 0

    for char, group_id, fallback_name in base_entries:
        if char in seen_chars:
            continue
        seen_chars.add(char)

        key = strip_vs16(char)
        name = cldr_names.get(key) or fallback_name
        if not name:
            continue

        kws = [k for k in cldr_keywords.get(key, []) if k != name]
        scs = shortcodes_map.get(key, [])
        vibes = vibes_by_key.get(key, [])

        # Verify single Fitzpatrick modifier produces an actual fully-qualified Unicode 16.0 sequence
        supports_tone = apply_single_skin_tone(char, SKIN_TONES[0]) in all_fq
        if supports_tone:
            skin_tone_count += 1

        if key in tier3_keys:
            tier = 3
        elif key in tier2_keys:
            tier = 2
        elif scs:
            tier = 1
        else:
            tier = 0

        entry: dict[str, object] = {
            "c": char,
            "n": name,
            "g": group_id,
        }
        if kws:
            entry["k"] = kws
        if scs:
            entry["s"] = scs
        if vibes:
            entry["v"] = vibes
        if supports_tone:
            entry["t"] = True
        if tier > 0:
            entry["p"] = tier
        items.append(entry)

    payload = json.dumps(items, ensure_ascii=False, separators=(",", ":"))
    out_path.write_text(payload + "\n", encoding="utf-8")
    size_kb = out_path.stat().st_size / 1024.0
    print(
        f"Wrote {len(items)} base emojis ({skin_tone_count} skin-toneable) to {out_path} ({size_kb:.1f} KB)",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
