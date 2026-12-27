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

# C also has the sound of the custom group R
private def custom_set : PhonemeSet
  PhonemeSet.new(CONSONANTS, VOWELS).tap(&.add_custom_group('R', ["r"] of String | IPA::Phoneme))
end

private def template(pattern : String, onset : Array(String)? = nil, coda : Array(String)? = nil) : SyllableTemplate
  SyllableTemplate.new(pattern, allowed_clusters: onset, allowed_coda_clusters: coda)
end

private def syllables(template : SyllableTemplate, set = custom_set, map : RomanizationMap? = nil, count = 1000) : Array(Array(String))
  (1..count).map { template.generate(set, :initial, map) }
end

# Everything a pattern with one vowel at the end puts before it
private def cluster_starts(pattern : String, clusters : Array(String)?, set = custom_set, map : RomanizationMap? = nil) : Array(String)
  syllables(template(pattern, onset: clusters), set, map).map { |s| s[0...-1].join }.uniq!.sort!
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

    it "pays for doubled sounds with what the syllables leave" do
      doubles = ->(budget : Int32?, escalation : Float32, pattern : String) do
        b = builder([pattern], 4..4).enable_gemination.enable_vowel_lengthening
          .with_gemination_cost(3).with_vowel_lengthening_cost(3).with_doubling_escalation(escalation)
        b = b.with_complexity_budget(budget) if budget
        words(b, 100).map(&.scan(/(.)\1/).size).uniq!.sort!
      end

      doubles.call(2, 2.0_f32, "CV").should eq([0])
      doubles.call(3, 2.0_f32, "CV").should eq([1])
      doubles.call(8, 2.0_f32, "CV").should eq([1]) # The second costs 6
      doubles.call(9, 2.0_f32, "CV").should eq([2])
      doubles.call(9, 1.0_f32, "CV").should eq([3])
      doubles.call(6, 2.0_f32, "CVC").should eq([0]) # Four codas cost 4
      doubles.call(nil, 2.0_f32, "CV").should eq([6]) # Every consonant but the first, every vowel but the last
    end

    it "doubles sounds anywhere in the word when the budget is for one" do
      generated = words(builder(%w(CV), 3..3).enable_gemination.with_complexity_budget(3), 400)
      share(generated, &.matches?(/\A..(.)\1/)).should be_close(0.5, 0.12)
    end

    it "makes each further hiatus cost more" do
      # Three hiatuses cost 3 or 1 + 2 + 4, which leaves enough for a doubled consonant or not
      {1.0_f32 => true, 2.0_f32 => false}.each do |escalation, doubled|
        templates = [SyllableTemplate.new("CV", hiatus_probability: 1.0)]
        b = builder(%w(CV), 3..3).with_syllable_templates(templates).enable_gemination
          .with_hiatus_cost(1).with_gemination_cost(3).with_hiatus_escalation(escalation).with_complexity_budget(6)
        words(b, 100).each { |word| word.matches?(/([^aeiou])\1/).should eq(doubled) }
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

  describe "clusters with custom groups" do
    it "only gives the clusters that fit the groups" do
      cluster_starts("CRV", %w(pr tr sp st kl)).should eq(%w(pr tr))
      cluster_starts("CCRV", %w(str spr pr stl)).should eq(%w(spr str))
    end

    it "finds the one cluster that fits among many" do
      many = CONSONANTS.reject("r").each_cartesian(%w(m n)).map(&.join).to_a
      cluster_starts("CRV", many + ["br"]).should eq(%w(br))
    end

    it "allows any combination when no cluster fits" do
      [nil, [] of String, %w(st kl), %w(str), %w(p), [""]].each do |clusters|
        starts = cluster_starts("CRV", clusters)
        starts.should contain("mr")
        starts.should contain("pr")
        starts.each(&.should(match(/\A[^aeiou]r?\z/)))
        starts.should_not contain("rr")
      end
    end

    it "uses the list for the end of the syllable" do
      endings = syllables(template("CVRC", onset: %w(rp), coda: %w(rt rk))).map(&.last(2).join).uniq.sort
      endings.should eq(%w(rk rt))
      syllables(template("CVRC", onset: %w(rt), coda: %w(st))).map(&.last(2).join).should contain("rm")
    end

    it "handles both ends of one syllable" do
      syllables(template("CRVRC", onset: %w(pr), coda: %w(rt))).uniq { |s| s.first(2) + s.last(2) }.map { |s| s.first(2) + s.last(2) }
        .should eq([%w(p r r t)])
    end

    it "still gives a single consonant for CC beside a custom group without clusters" do
      syllables(template("CCRV", onset: [] of String)).each(&.size.should(be <= 3))
      syllables(template("CCV", onset: [] of String)).each(&.size.should(eq(2)))
    end

    it "takes sounds that are only in the custom group" do
      set = PhonemeSet.new(%w(p t m), VOWELS)
      set.add_custom_group('R', ["r", "ɹ"] of String | IPA::Phoneme)
      cluster_starts("CRV", %w(pr tɹ), set).should eq(%w(pr tɹ))
    end

    it "gives both sounds of a repeated group" do
      set = custom_set
      set.add_custom_group('F', ["f", "s"] of String | IPA::Phoneme)
      syllables(SyllableTemplate.new("FFV"), set).map(&.first(2).join).uniq.sort.should eq(%w(fs sf))
    end

    it "can still give a vowel from a group with vowels and consonants" do
      set = custom_set
      set.add_custom_group('X', ["r", "a"] of String | IPA::Phoneme)
      cluster_starts("CXV", %w(pr), set).select(&.ends_with?("r")).should eq(%w(pr))
      cluster_starts("CXV", %w(pr), set).should contain("ma")
    end

    it "leaves out a group without sounds" do
      set = custom_set
      set.add_custom_group('E', [] of String | IPA::Phoneme)
      syllables(SyllableTemplate.new("CEV"), set).each(&.size.should(eq(2)))
    end

    it "applies weights and constraints to fitting clusters" do
      set = custom_set
      set.add_weight("p", 1.0_f32)
      set.add_weight("t", 0.0_f32)
      cluster_starts("CRV", %w(pr tr), set).should eq(%w(pr))
      SyllableTemplate.new("CRV", ["^p"], allowed_clusters: %w(pr tr)).tap do |template|
        syllables(template).map(&.first(2).join).uniq.should eq(%w(tr))
      end
    end

    it "gives a single consonant when the constraints rule out every fitting cluster" do
      syllables(SyllableTemplate.new("CRV", ["pr"], allowed_clusters: %w(pr)), count: 50).each(&.size.should(eq(2)))
    end

    it "reads clusters as spellings or IPA" do
      map = RomanizationMap.new({"t" => "t", "h" => "h", "s" => "s", "θ" => "th", "ʃ" => "sh", "t͡ʃ" => "ch", "tʰ" => "tt", "r" => "r"})
      set = PhonemeSet.new(map.mappings.keys, VOWELS)
      set.add_custom_group('R', ["r"] of String | IPA::Phoneme)

      {"thr" => "θr", "θr" => "θr", "shr" => "ʃr", "ʃr" => "ʃr", "chr" => "t͡ʃr", "t͡ʃr" => "t͡ʃr", "ttr" => "tʰr", "tʰr" => "tʰr"}.each do |text, sounds|
        cluster_starts("CRV", [text], set, map).should eq([sounds])
        cluster_starts("CCV", [text], set, map).should eq([sounds])
      end
    end
  end

  describe "doubling per pattern" do
    it "never doubles with 0, whatever the general setting" do
      words(builder(%w(CV), 3..3).with_syllable_templates([SyllableTemplate.new("CV", gemination_probability: 0.0, vowel_lengthening_probability: 0.0)])
        .enable_gemination.enable_vowel_lengthening).each(&.should_not(match(/(.)\1/)))
    end

    it "uses the general setting when not set" do
      template = SyllableTemplate.new("CV")
      template.gemination_probability.should be_nil
      template.vowel_lengthening_probability.should be_nil

      words(builder(%w(CV), 3..3).enable_gemination).each(&.should(match(/([^aeiou])\1.([^aeiou])\2/)))
      words(builder(%w(CV), 2..2).enable_vowel_lengthening).each(&.should(match(/([aeiou])\1/)))
      words(builder(%w(CV), 3..3)).each(&.should_not(match(/(.)\1/)))
    end

    it "doubles more as the setting rises" do
      shares = [0.0_f32, 0.2_f32, 0.5_f32, 1.0_f32].map do |own|
        templates = [SyllableTemplate.new("CV", gemination_probability: own)]
        share(words(builder(%w(CV), 2..2).with_syllable_templates(templates).enable_gemination, 1000)) { |w| w.matches?(/(.)\1/) }
      end
      shares.first.should eq(0)
      shares.last.should eq(1)
      shares.each_cons_pair { |low, high| high.should be > low }
    end

    it "stays off when the general setting is 0" do
      templates = [SyllableTemplate.new("CV", gemination_probability: 1.0, vowel_lengthening_probability: 1.0)]
      words(builder(%w(CV), 3..3).with_syllable_templates(templates).disable_gemination.disable_vowel_lengthening)
        .each(&.should_not(match(/(.)\1/)))
    end

    it "applies each pattern's own setting, also when their shapes look alike" do
      set = {'C' => %w(p t k), 'V' => %w(a i), 'N' => %w(m n)}.transform_values(&.map(&.as(String | IPA::Phoneme)))
      templates = [SyllableTemplate.new("CV", gemination_probability: 0.0), SyllableTemplate.new("NV", gemination_probability: 1.0)]
      generated = words(builder(%w(CV), 3..3).with_phonemes(set).with_syllable_templates(templates).enable_gemination)

      generated.each(&.should_not(match(/([ptk])\1|[ai][mn][ai]/)))
      generated.count(&.matches?(/(mm|nn)/)).should be > 0
    end

    it "ignores doubles in analyzed words for a pattern with 0" do
      map = (CONSONANTS + VOWELS).to_h { |p| {p, p} }
      analysis = Analyzer.new(RomanizationMap.new(map)).analyze(%w(katta takka patta kappa))
      templates = [SyllableTemplate.new("CV", gemination_probability: 0.0)]
      words(builder(%w(CV), 3..3).with_syllable_templates(templates).with_romanization(map).with_analysis(analysis).enable_gemination)
        .each(&.should_not(match(/([ptk])\1/)))
    end

    it "keeps a required start and end as they are" do
      b = builder(%w(CV), 4..4).starting_with_sequence("kata").ending_with_sequence("ita").enable_gemination.enable_vowel_lengthening
      words(b).each(&.should(match(/\Akata.*ita\z/)))

      never = [SyllableTemplate.new("CV", gemination_probability: 0.0)]
      words(builder(%w(CV), 2..2).with_syllable_templates(never).starting_with_sequence("kat").enable_gemination).each(&.should_not(contain("tt")))
    end
  end

  # Without a romanization map, words are written in the symbols themselves
  describe "doubling and long sounds" do
    it "never lengthens a long vowel, but always the short ones" do
      generated = words(builder(%w(CV), 3..3, vowels: %w(a aː eˑ ãː aːi)).enable_vowel_lengthening, 1000)
      generated.each(&.should_not(match(/(aː|eˑ|ãː|aːi)\1/)))
      # Every short /a/ is doubled, except at the end of the word
      generated.each(&.should_not(match(/(?<!a)a(?![aː]|\z)/)))
      generated.count(&.includes?("aa")).should be > 0
    end

    it "never geminates a long consonant, but always the short ones" do
      generated = words(builder(%w(CV), 3..3, consonants: %w(t tː nˑ t͡sː)).enable_gemination, 1000)
      generated.each(&.should_not(match(/(tː|nˑ|t͡sː)\1/)))
      # Every short /t/ between vowels is doubled
      generated.each(&.should_not(match(/[aeiou]t[aeiou]/)))
      generated.count(&.includes?("tt")).should be > 0
    end

    it "doesn't double a short sound next to its long form" do
      hiatus = [SyllableTemplate.new("CV", hiatus_probability: 1.0)]
      generated = words(builder(%w(CV), 2..2, vowels: %w(a aː)).with_syllable_templates(hiatus).enable_vowel_lengthening)
      generated.each(&.should_not(match(/aaaː|aːaa/)))
      generated.count(&.includes?("aaː")).should be > 0
      generated.count(&.matches?(/aːa(?!ː)/)).should be > 0

      generated = words(builder(%w(CVC), 2..2, consonants: %w(t tː)).enable_gemination)
      generated.each(&.should_not(contain("tttː")))
      generated.count(&.includes?("ttː")).should be > 0
    end

    it "ignores long doubles in analyzed words" do
      map = %w(k t tː a aː).to_h { |p| {p, p} }
      analysis = Analyzer.new(RomanizationMap.new(map)).analyze(%w(kaːaːta katːtːa taːaːka))
      analysis.vowel_lengthening_patterns.has_key?("aːaː").should be_true
      analysis.gemination_patterns.has_key?("tːtː").should be_true

      words(builder(%w(CV), 3..3, %w(k t tː), %w(a aː)).with_romanization(map).with_analysis(analysis)
        .with_gemination_probability(0.1).with_vowel_lengthening_probability(0.1), 1000)
        .each(&.should_not(match(/(aː|tː)\1/)))
    end

    it "still doubles diphthongs" do
      words(builder(%w(CV), 2..2, vowels: %w(ai)).enable_vowel_lengthening).each(&.should(contain("aiai")))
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
