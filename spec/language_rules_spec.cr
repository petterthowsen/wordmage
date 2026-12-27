require "./spec_helper"

include WordMage

private def rule_builder(patterns = ["CV", "CVC"], syllables = 1..3)
  GeneratorBuilder.create
    .with_phonemes(%w(p t k s r), %w(a o e i))
    .with_syllable_patterns(patterns)
    .with_syllable_count(SyllableCountSpec.range(syllables.begin, syllables.end))
end

private def many(builder, count = 400)
  generator = builder.with_complexity_budget(20).build
  Array.new(count) { generator.generate }
end

describe ForbiddenSequence do
  it "matches slots next to each other, anywhere or at an edge" do
    word = %w(s a s r a)
    ForbiddenSequence.new([["s"], ["r", "l"]]).in?(word).should be_true
    ForbiddenSequence.new([["s"], ["l"]]).in?(word).should be_false
    ForbiddenSequence.new([["r"]], at_start: true).in?(word).should be_false
    ForbiddenSequence.new([["s"]], at_start: true).in?(word).should be_true
    ForbiddenSequence.new([["r"], ["a"]], at_end: true).in?(word).should be_true
    ForbiddenSequence.new([["s"], ["a"]], at_end: true).in?(word).should be_false
    ForbiddenSequence.new([["s"]], at_start: true, at_end: true).in?(word).should be_false
    ForbiddenSequence.new([] of Array(String)).in?(word).should be_false
  end

  it "compares whole sounds" do
    ForbiddenSequence.new([["s"], ["t"]]).in?(["s", "tʃ", "a"]).should be_false
  end

  it "keeps sequences out of words, also across syllables" do
    many(rule_builder).any?(&.includes?("sr")).should be_true
    many(rule_builder.with_forbidden_sequences([ForbiddenSequence.new([["s"], ["r"]])])).any?(&.includes?("sr")).should be_false
  end

  it "raises when nothing is left" do
    all = ForbiddenSequence.new([%w(p t k s r)], at_start: true)
    expect_raises(GenerationError) { rule_builder.with_forbidden_sequences([all]).build.generate }
  end
end

describe "Harmony between groups" do
  front_and_back = [["e"], ["a", "o"]]

  it "never mixes groups at full strength, also past neutral vowels" do
    words = many(rule_builder.with_vowel_harmony(VowelHarmony.from_groups(front_and_back)))
    words.none? { |word| word.includes?('e') && word.matches?(/[ao]/) }.should be_true
    words.any?(&.matches?(/e.*i.*e/)).should be_true
    words.any?(&.matches?(/[ao].*i/)).should be_true
  end

  it "holds inside a syllable too" do
    words = many(rule_builder(["CVV", "CV"]).with_vowel_harmony(VowelHarmony.from_groups(front_and_back)))
    words.none? { |word| word.includes?('e') && word.matches?(/[ao]/) }.should be_true
  end

  it "allows some mixing at a lower strength" do
    mixed = ->(strength : Float32) do
      many(rule_builder(["CV"], 3..3).with_vowel_harmony(VowelHarmony.from_groups(front_and_back, strength)), 1500)
        .count { |word| word.includes?('e') && word.matches?(/[ao]/) }
    end
    mixed.call(0.8_f32).should be > 0
    mixed.call(0.8_f32).should be < mixed.call(0.1_f32)
  end

  it "treats a vowel in several groups as neutral" do
    VowelHarmony.from_groups([["e", "i"], ["a", "i"]]).groups.should eq([["e"], ["a"]])
  end
end

describe "Position of patterns" do
  weights = {:initial => 0.0_f32, :medial => 0.0_f32, :final => 1.0_f32, :single => 1.0_f32}

  it "uses a pattern only where it has a weight" do
    templates = [SyllableTemplate.new("CV", position_weights: {:initial => 1.0_f32, :medial => 1.0_f32, :final => 1.0_f32, :single => 1.0_f32}),
                 SyllableTemplate.new("CVC", position_weights: weights)]
    many(rule_builder(syllables: 3..3).with_syllable_templates(templates)).all?(&.matches?(/^(.[aoei]){3}.?$/)).should be_true
    many(rule_builder(syllables: 1..1).with_syllable_templates(templates)).any?(&.size.== 3).should be_true
  end

  it "raises when no pattern may be used" do
    expect_raises(GenerationError) do
      rule_builder(syllables: 2..2).with_syllable_templates([SyllableTemplate.new("CV", position_weights: weights)]).build.generate
    end
  end

  it "counts a one-syllable word as initial without a weight for it" do
    SyllableTemplate.new("CV", position_weights: {:initial => 0.5_f32}).weight_at(:single).should eq(0.5_f32)
    SyllableTemplate.new("CV").weight_at(:single).should be_nil
  end
end

describe "GeneratorBuilder#scale_weights" do
  it "makes sounds more or less common, and keeps the others" do
    text = many(rule_builder(["CV"]).scale_weights({"p" => 4.0_f32, "t" => 0.2_f32})).join
    text.count('p').should be > text.count('k') * 2
    text.count('t').should be < text.count('k')
    text.count('t').should be > 0
  end

  it "adjusts weights that were set before" do
    text = many(rule_builder(["CV"]).with_weights({"p" => 1.0_f32, "t" => 0.0_f32, "k" => 1.0_f32, "s" => 1.0_f32, "r" => 1.0_f32}).scale_weights({"p" => 0.2_f32})).join
    text.count('t').should eq(0)
    text.count('p').should be < text.count('k')
  end
end
