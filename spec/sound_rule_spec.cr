require "./spec_helper"

include WordMage

private SOUNDS = %w(p t k b d g s z ʃ r l m n ŋ v j a e i o u ä ø y).to_h { |sound| {sound, sound == "ʃ" ? "sh" : sound} }
private GROUPS = {"C" => %w(p t k b d g s z ʃ r l m n ŋ v j), "V" => %w(a e i o u ä ø y), "N" => %w(m n ŋ)}
private READER = SoundRule::Reader.new(SOUNDS, GROUPS)

private def rule(target, result, before = "", after = "", stress = SoundRule::Stress::Any)
  READER.read(target, result, before, after, stress)
end

# Stress is placed on the second to last syllable, with "tr" and "sp" as onsets
private def apply(word : String, *rules : SoundRule, stressed = true, changed = [] of Int32)
  syllabifier = Syllabifier.new(GROUPS["V"], GROUPS["C"], [[["t"], ["r"]], [["s"], ["p"]]])
  sounds = word.chars.map(&.to_s)
  syllables = syllabifier.split(sounds)
  index = Stress.new(:second_to_last).syllable(syllables.size)
  result = SoundChanges.new(rules.to_a.map(&.itself), syllabifier, READER)
    .apply(sounds, syllables, stressed && index ? [index] : [] of Int32) { |number| changed << number }
  Stress.mark(result.sounds, result.syllables, result.stressed)
end

private def plain(word, *rules)
  apply(word, *rules, stressed: false)
end

private def problem(target, result, before = "", after = "")
  expect_raises(SoundRule::Invalid) { rule(target, result, before, after) }.message
end

describe IPA::Features do
  it "knows sounds and the marks on them" do
    IPA::Features.new("k").has?("stop").should be_true
    IPA::Features.new("k").has?("voiceless").should be_true
    IPA::Features.new("tʰ").has?("aspirated").should be_true
    IPA::Features.new("tʰ").has?("alveolar").should be_true
    IPA::Features.new("tʃ").has?("affricate").should be_true
    IPA::Features.new("t͡ʃ").has?("stop").should be_false
    IPA::Features.new("eː").has?("front").should be_true
    IPA::Features.new("eː").has?("long").should be_true
    IPA::Features.new("ã").has?("nasal").should be_true
    IPA::Features.new("ç").has?("palatal").should be_true
    IPA::Features.new("ɡ").has?("voiced").should be_true
    IPA::Features.new("w").has?("glide").should be_true
    IPA::Features.new("ai").has?("vowel").should be_true
  end

  it "doesn't count what a sound can't have as the opposite" do
    IPA::Features.new("a").has?("voiceless").should be_false
    IPA::Features.new("k").has?("unrounded").should be_false
    IPA::Features.new("k").has?("nonsense").should be_false
  end

  it "counts /a/ as central" do
    IPA::Features.new("a").has?("front").should be_false
    IPA::Features.new("a").has?("central").should be_true
    IPA::Features.new("æ").has?("front").should be_true
  end

  it "changes features" do
    {
      {"k", "voiced"} => "g", {"z", "voiceless"} => "s", {"b", "fricative"} => "β", {"t", "fricative"} => "s",
      {"k", "palatal"} => "c", {"p", "nasal"} => "m", {"t", "tap"} => "ɾ", {"m", "stop"} => "b", {"t", "affricate"} => "t͡s",
      {"u", "front"} => "y", {"o", "front"} => "ø", {"i", "back"} => "ɯ", {"e", "high"} => "i", {"o", "high"} => "u",
      {"i", "mid"} => "e", {"o", "low"} => "ɒ", {"y", "unrounded"} => "i", {"a", "back"} => "ɑ", {"a", "front"} => "æ", {"ɑ", "front"} => "æ", {"a", "high"} => "ɨ", {"ə", "front"} => "e",
      {"a", "long"} => "aː", {"aː", "short"} => "a", {"a", "nasal"} => "ã", {"t", "aspirated"} => "tʰ", {"tʰ", "voiced"} => "dʰ",
      {"i", "front"} => "i",
    }.each { |(sound, feature), result| IPA::Features.new(sound).with([feature]).should eq(result.unicode_normalize) }
  end

  it "gives nothing when there is no such sound" do
    IPA::Features.new("ʔ").with(["voiced"]).should be_nil
    IPA::Features.new("k").with(["rounded"]).should be_nil
    IPA::Features.new("a").with(["velar"]).should be_nil
    IPA::Features.new("k").with(["vowel"]).should be_nil
  end
end

describe SoundChanges do
  it "changes sounds before and after others" do
    soften = rule("k", "tʃ", before: "[front vowel]")
    plain("kikaka", soften).should eq("tʃikaka")
    plain("kake", soften).should eq("katʃe")
    plain("aska", rule("k", "g", after: "s")).should eq("asga")
    plain("ataka", rule("t, k", "d, g", after: "V", before: "V")).should eq("adaga")
  end

  it "models well-known rules" do
    # German final devoicing
    devoice = rule("[voiced obstruent]", "[voiceless]", before: "#")
    plain("tag", devoice).should eq("tak")
    plain("tage", devoice).should eq("tage")
    # Spanish lenition
    lenition = rule("[voiced stop]", "[fricative]", after: "[vowel]", before: "[vowel]")
    plain("lobo", lenition).should eq("loβo")
    # English flapping
    apply("matila", rule("t, d", "ɾ", after: "V", before: "V", stress: SoundRule::Stress::Unstressed)).should eq("maˈtila")
    apply("bata", rule("t, d", "ɾ", after: "V", before: "V", stress: SoundRule::Stress::Unstressed)).should eq("ˈbaɾa")
    # Nasals take the place of the next sound
    plain("inpa", rule("n", "m", before: "[bilabial]")).should eq("impa")
  end

  it "reduces unstressed vowels" do
    apply("kapata", rule("a", "ə", stress: SoundRule::Stress::Unstressed)).should eq("kəˈpatə")
    # No stress, so there is nothing to tell apart
    plain("kapata", rule("a", "ə", stress: SoundRule::Stress::Unstressed)).should eq("kapata")
    plain("kapata", rule("a", "ə", stress: SoundRule::Stress::Stressed)).should eq("kapata")
  end

  it "knows edges" do
    plain("kak", rule("k", "x", before: "#")).should eq("kax")
    plain("kak", rule("k", "x", after: "#")).should eq("xak")
    plain("alka", rule("l", "w", before: ".")).should eq("awka")
    plain("ala", rule("l", "w", before: ".")).should eq("ala")
    plain("kak kak", rule("k", "x", before: "#")).should eq("kax kax")
  end

  it "looks past any number of sounds" do
    umlaut = rule("a", "e", before: "C*i")
    plain("aksti", umlaut).should eq("eksti")
    plain("ai", umlaut).should eq("ei")
    plain("akoi", umlaut).should eq("akoi")
    plain("ikta", rule("a", "e", after: "iC*")).should eq("ikte")
  end

  it "removes sounds" do
    plain("hata", rule("h", "∅", after: "#")).should eq("ata")
    plain("kata", rule("a", "", before: "#")).should eq("kat")
    plain("skita", rule("sk", "ʃ")).should eq("ʃita")
  end

  it "adds sounds, and splits the syllables again" do
    apply("spata", rule("", "e", after: "#", before: "sC")).should eq("eˈspata")
    plain("amla", rule("", "b", after: "m", before: "l")).should eq("ambla")
    plain("ka", rule("", "ʔ", before: "#")).should eq("kaʔ")
  end

  it "keeps the stress in place" do
    apply("kapatra", rule("t", "tʃ", before: "r")).should eq("kaˈpatʃra")
    # "tr" stays one onset, although "tʃr" isn't one of the language
    apply("patrana", rule("t", "tʃ", before: "r")).should eq("paˈtʃrana")
    # The stressed vowel is gone, so the nearest one takes the stress
    apply("kapina", rule("i", "∅")).should eq("ˈkapna")
  end

  it "applies rules in order, and each to the whole word at once" do
    first, second = rule("k", "g", before: "a"), rule("g", "ŋ")
    plain("kaka", first, second).should eq("ŋaŋa")
    plain("kaka", second, first).should eq("gaga")
    plain("aaa", rule("a", "e", after: "a")).should eq("aee")
  end

  it "tells which rules changed something" do
    changed = [] of Int32
    apply("kata", rule("p", "b"), rule("t", "d"), rule("k", "k"), changed: changed)
    changed.should eq([1])
  end

  it "stays fast with several stars, and with rules that keep adding" do
    many = rule("a", "e", before: "[vowel]*V*V*V*V*V*#")
    adding = Array.new(40) { rule("", "aaaa", after: "a") }
    started = Time.instant
    plain("a" * 200 + "k", many).should eq("a" * 200 + "k")
    plain("ka", adding[0], adding[1], adding[2], adding[3], adding[4], adding[5], adding[6], adding[7]).size.should be <= SoundChanges::MAX_SOUNDS
    (Time.instant - started).should be < 1.second
  end

  it "leaves sounds alone that can't change that way" do
    plain("taʔa", rule("[stop]", "[voiced]")).should eq("daʔa")
  end
end

describe SoundRule::Reader do
  it "reads spellings, symbols, other IPA and groups" do
    plain("kaʃa", rule("sh", "s")).should eq("kasa")
    plain("kaʃa", rule("ʃ", "ɕ")).should eq("kaɕa")
    plain("kana", rule("N", "l")).should eq("kala")
    # A symbol of the language isn't a group
    reader = SoundRule::Reader.new({"N" => "N"}, {"N" => ["m"]})
    reader.read("N", "m").changes.first.first.first.fits?("m").should be_false
  end

  it "writes sounds as the language does" do
    reader = SoundRule::Reader.new({"t" => "t", "ts" => "c"})
    syllabifier = Syllabifier.new(["a"])
    SoundChanges.new([reader.read("t", "[affricate]")], syllabifier, reader).apply(%w(t a), syllabifier.split(%w(t a)), [] of Int32).sounds.should eq(%w(ts a))
  end

  it "says what is wrong" do
    problem("p, t", "b, d, g").should eq("There are 2 sounds to change, but 3 to change them to. Give one for all, or one for each.")
    problem("k", "g", before: "[frnt vowel]").should eq("“frnt” isn't a feature.")
    problem("k", "[vowel]").should eq("A sound can't be made “vowel”.")
    problem("k", "[-stop]").should eq("A sound can't be made “-stop”.")
    problem("sk", "[voiced]").should eq("[voiced] can only change one sound at a time.")
    problem("k", "g", before: "[vowel").should eq("A [ has no ].")
    problem("k", "g", before: "[]").should eq("There is nothing between the brackets.")
    problem("k", "Q").should eq("“Q” is no sound or group of this language, nor an IPA symbol.")
    problem("k", "V").should eq("“V” is no sound or group of this language, nor an IPA symbol.")
    problem("k", "#").should eq("“#” can't be in what a sound becomes.")
    problem("k#", "g").should eq("Edges and * can only be used in what comes before or after.")
    problem("k", "g", before: "*a").should eq("* must follow a sound, a group or [features].")
    problem("", "").should eq("Say what changes, or what to add.")
    problem("", "e").should eq("Say where to add the sound.")
  end
end
