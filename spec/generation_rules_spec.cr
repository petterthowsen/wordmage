require "./spec_helper"

include WordMage

private CONSONANTS = %w(p t k b d g m n s l r)
private VOWELS     = %w(a e i o u)

private def builder(patterns : Array(String), syllables : Range(Int32, Int32), consonants = CONSONANTS, vowels = VOWELS)
  GeneratorBuilder.create
    .with_phonemes(consonants, vowels)
    .with_syllable_patterns(patterns)
    .with_syllable_count(SyllableCountSpec.range(syllables.begin, syllables.end))
end

private def words(builder, count = 300) : Array(String)
  generator = builder.build
  (1..count).map { generator.generate }
end

private def shape(word : String) : String
  word.gsub(/[aeiou]/, "V").gsub(/[^V]/, "C")
end

private def share(words : Array(String), & : String -> Bool) : Float64
  words.count { |w| yield w } / words.size
end

describe "generation rules" do
  describe "complexity budget" do
    it "allows more complex words step by step" do
      templates = %w(CV CVC CCV).map do |pattern|
        SyllableTemplate.new(pattern, allowed_clusters: %w(pr tr kr), allowed_coda_clusters: [] of String)
      end
      shares = [0, 1, 3, 8].map do |budget|
        generated = words(builder(["CV"], 3..3).with_syllable_templates(templates).with_cluster_cost(4).with_complexity_budget(budget), 1000)
        generated.sum { |w| shape(w).count('C') - 3 } / generated.size
      end

      shares.first.should eq(0)
      shares.each_cons_pair { |low, high| high.should be > low }
    end

    it "uses the cheapest patterns the language has when the budget is spent" do
      words(builder(%w(CVC CVCC), 2..2).with_complexity_budget(0)).each do |word|
        shape(word).should eq("CVCCVC")
      end
    end
  end

  describe "clusters" do
    it "generates the onset cluster of CCVC" do
      template = SyllableTemplate.new("CCVC", allowed_clusters: %w(st pl))
      set = PhonemeSet.new(CONSONANTS, VOWELS)

      100.times do
        syllable = template.generate(set, :initial)
        syllable.size.should eq(4)
        %w(st pl).should contain(syllable.first(2).join)
      end
    end

    it "keeps custom groups next to a cluster" do
      set = PhonemeSet.new(CONSONANTS, VOWELS)
      set.add_custom_group('N', ["m", "n"] of String | IPA::Phoneme)
      syllable = SyllableTemplate.new("CCVN", allowed_clusters: ["pl"]).generate(set, :initial)

      syllable.size.should eq(4)
      %w(m n).should contain(syllable.last)
    end
  end

  describe "sequential mode" do
    it "handles long words" do
      generated = words(builder(%w(CV), 9..9).sequential_mode, 20)
      generated.uniq.size.should eq(20)
      generated.each(&.size.should eq(18))
    end

    it "stops when all combinations are used up" do
      words(builder(%w(CV), 1..1, %w(p t), %w(a i)).sequential_mode, 5).should eq(["pa", "pi", "ta", "ti", ""])
    end
  end

  describe "required sequences" do
    [
      { %w(CV CVC), 1..1, "ka", nil},
      { %w(CV CVC), 1..1, nil, "an"},
      { %w(CV CVC), 1..1, "k", "s"},
      { %w(CV CVC), 1..3, "kata", nil},
      { %w(CV), 2..2, nil, "a"},
      { %w(CV), 2..3, "ka", "ta"},
    ].each do |patterns, syllables, starts, ends|
      it "honours start #{starts.inspect} and end #{ends.inspect} with #{patterns} and #{syllables} syllables" do
        b = builder(patterns, syllables).with_complexity_budget(6)
        b.starting_with_sequence(starts) if starts
        b.ending_with_sequence(ends) if ends

        words(b).each do |word|
          word.should start_with(starts || "")
          word.should end_with(ends || "")
          syllables.should contain(shape(word).count('V'))
        end
      end
    end

    it "does not form a cluster or hiatus the patterns don't have" do
      words(builder(%w(CV CVC), 2..2).ending_with_sequence("s")).each { |w| w.should_not match(/[^aeiou]{2}$/) }
      words(builder(%w(CV CVC), 2..2).ending_with_sequence("an")).each { |w| w.should_not match(/[aeiou]{2}/) }
    end

    it "sets the thematic vowel, whatever its spelling" do
      b = builder(%w(CV), 3..3, vowels: VOWELS + ["y"]).with_romanization({"y" => "é"}).with_thematic_vowel("é")
      words(b).each(&.should end_with("é"))
    end

    it "raises instead of returning a word that breaks the settings" do
      expect_raises(GenerationError, "starting with 'kata'") do
        builder(%w(CV), 1..1).starting_with_sequence("kata").build.generate
      end
      expect_raises(GenerationError) { builder(%w(CV), 2..2).starting_with(:vowel).build.generate }
    end
  end

  describe "similarity to analyzed words" do
    lexicon = %w(pata tapa pati tipa patat tapi pitat apata tatapi pat tip)

    it "grows gradually with the weight factor" do
      foreign = [0, 30, 70, 100].map do |factor|
        b = builder(%w(CV CVC), 2..2).with_romanization((CONSONANTS + VOWELS).to_h { |p| {p, p} })
          .with_analysis_of_words(lexicon, analysis_weight_factor: factor.to_f32)
          .with_syllable_count(SyllableCountSpec.exact(2))
        letters = words(b, 1000).join
        letters.count { |c| !"ptai".includes?(c) } / letters.size
      end

      foreign.each_cons_pair { |low, high| high.should be < low }
      foreign.last.should eq(0)
    end

    it "only uses the analyzed words' consonants in clusters at full similarity" do
      map = (CONSONANTS + VOWELS).to_h { |p| {p, p} }
      analysis = Analyzer.new(RomanizationMap.new(map)).analyze(%w(trata pratak tapra kapat))
      [["tr", "pr", "gl", "sm"], nil].each do |clusters|
        template = SyllableTemplate.new("CCV", allowed_clusters: clusters)
        generator = builder(%w(CV), 2..2).with_syllable_templates([template]).with_romanization(map)
          .with_analysis(analysis, analysis_weight_factor: 100.0_f32).with_syllable_count(SyllableCountSpec.exact(2))
        words(generator).each(&.should_not(match(/[bdgmnsl]/)))
      end
    end

    it "adds no doubles from the analyzed words when doubling is off" do
      map = (CONSONANTS + VOWELS).to_h { |p| {p, p} }
      analysis = Analyzer.new(RomanizationMap.new(map)).analyze(%w(katta takka patta kappa))
      template = SyllableTemplate.new("CV", gemination_probability: 0.5_f32)
      generator = builder(%w(CV), 3..3).with_syllable_templates([template]).with_romanization(map)
        .with_analysis(analysis, analysis_weight_factor: 100.0_f32)

      share(words(generator)) { |w| w.matches?(/([ptk])\1/) }.should be > 0
      share(words(generator.with_gemination_probability(0.0_f32))) { |w| w.matches?(/([ptk])\1/) }.should eq(0)
    end

    it "applies vowel harmony" do
      harmony = VowelHarmony.new({"a" => {"a" => 1.0_f32, "i" => 0.0_f32}, "i" => {"a" => 0.0_f32, "i" => 1.0_f32}}, 1.0_f32)
      words(builder(%w(CV), 3..3, vowels: %w(a i)).with_vowel_harmony(harmony)).each do |word|
        word.count("ai").should eq(3)
        word.gsub(/[^ai]/, "").chars.uniq.size.should eq(1)
      end
    end

    it "derives harmony that prefers common transitions over unseen ones" do
      map = RomanizationMap.new((CONSONANTS + VOWELS).to_h { |p| {p, p} })
      harmony = Analyzer.new(map).analyze(%w(kata pata tama miti kiti)).generate_vowel_harmony(strength: 1.0_f32)
      harmony.get_transition_weight("a", "a").should be > harmony.get_transition_weight("a", "i")
    end
  end

  describe "vowels" do
    it "uses custom vowels as often as others" do
      generated = words(builder(%w(CV), 2..2, vowels: %w(a ã aː e)), 2000).join.unicode_normalize(:nfc)
      generated.count('ã').should be_close(1000, 200)
      generated.count('ː').should be_close(1000, 200)
    end

    it "keeps vowels outside the basic set with a required start" do
      share(words(builder(%w(CV), 2..2, vowels: %w(ø ɯ)).starting_with_sequence("k"))) { |w| w.matches?(/[øɯ].*[øɯ]/) }.should eq(1)
    end

    it "recognises modified vowels and diphthongs" do
      %w(ø ɯ ã aː ai õː).each { |v| IPA::Utils.is_vowel?(v).should be_true }
      %w(j w kʷ t͡ʃ ʃ).each { |c| IPA::Utils.is_vowel?(c).should be_false }
    end

    it "analyzes /j/ spelled y as a consonant" do
      analysis = WordAnalyzer.new(RomanizationMap.new({"j" => "y", "a" => "a"})).analyze("yaya")
      analysis.syllable_patterns.should eq(%w(CV CV))
    end

    it "goes by the language's own vowels when given" do
      analyzer = WordAnalyzer.new(RomanizationMap.new({"X" => "x", "k" => "k"}), ["X"])
      analyzer.analyze("kxkx").syllable_count.should eq(2)
    end
  end
end
