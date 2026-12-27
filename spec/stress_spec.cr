require "./spec_helper"

include WordMage

private VOWELS     = %w(a e i o u y ä ö ɛ aː ai)
private CONSONANTS = %w(p t k b d g s z r l m n ŋ ʃ v j)

# "tr" => t, then r
private def with_onsets(clusters = [] of String, vowels = VOWELS, consonants = CONSONANTS)
  Syllabifier.new(vowels, consonants, clusters.map(&.chars.map { |char| [char.to_s] }))
end

private def split(word : String | Array(String), syllabifier = with_onsets(["tr", "pr", "str"]))
  sounds = word.is_a?(String) ? word.chars.map(&.to_s) : word
  syllabifier.split(sounds).map { |syllable| sounds[syllable.start, syllable.size].join }.join(".")
end

private def stressed(word : String, position : Stress::Position)
  sounds = word.chars.map(&.to_s)
  syllables = with_onsets(["tr", "pr"]).split(sounds)
  Stress.mark(sounds, syllables, [Stress.new(position).syllable(syllables.size)].compact)
end

private def followed(stem : String, index : Int32, form : String)
  sounds, form_sounds = stem.chars.map(&.to_s), form.chars.map(&.to_s)
  form_syllables = with_onsets.split(form_sounds)
  Stress.follow(sounds, with_onsets.split(sounds)[index], form_sounds, form_syllables)
end

describe Syllabifier do
  it "starts syllables with single consonants" do
    split("talo").should eq("ta.lo")
    split("kalino").should eq("ka.li.no")
    split("tan").should eq("tan")
    split("alo").should eq("a.lo")
  end

  it "follows the onsets for several consonants" do
    split("patra").should eq("pa.tra")
    split("patra", with_onsets).should eq("pat.ra")
    split("kanta").should eq("kan.ta")
    split("mostra").should eq("mo.stra")
    split("kaltra").should eq("kal.tra")
    split("stran").should eq("stran")
    split("pants").should eq("pants")
  end

  it "takes any sound of a slot" do
    slots = Syllabifier.new(VOWELS, CONSONANTS, [[%w(p t k), %w(r l)]])
    split("patra", slots).should eq("pa.tra")
    split("pakla", slots).should eq("pa.kla")
    split("palta", slots).should eq("pal.ta")
  end

  it "splits doubled consonants, also when they are an onset" do
    split("atta").should eq("at.ta")
    split("atta", with_onsets(["tt"])).should eq("at.ta")
    split("attra").should eq("at.tra")
  end

  it "counts a long vowel once, and different vowels apart" do
    split("taalo").should eq("taa.lo")
    split("teo").should eq("te.o")
    split(["t", "aː", "l", "o"]).should eq("taː.lo")
    split(["t", "a", "ː", "l", "o"]).should eq("taː.lo")
    split(["t", "ai", "l", "o"]).should eq("tai.lo")
  end

  it "keeps loose marks with their consonant" do
    split(["a", "t", "ʰ", "a"]).should eq("a.tʰa")
    split(["a", "n", "t", "ʰ", "a"]).should eq("an.tʰa")
  end

  it "takes syllabic consonants as vowels" do
    split(["v", "l̩", "k"], with_onsets(consonants: CONSONANTS + ["l̩"])).should eq("vl̩k")
    split(["b", "ʌ", "t", "n̩"]).should eq("bʌ.tn̩")
  end

  it "judges unknown sounds by their usual value" do
    split("tɔxa").should eq("tɔ.xa")
  end

  it "ends syllables at hyphens and spaces" do
    split("ap-ra").should eq("ap.ra")
    split("tan alo").should eq("tan.a.lo")
    split("--").should eq("")
  end

  it "finds none without vowels" do
    split("pst").should eq("")
    split("").should eq("")
  end
end

describe Stress do
  it "marks the start of the stressed syllable" do
    stressed("talo", :first).should eq("ˈtalo")           # Finnish
    stressed("kitaplar", :last).should eq("kitapˈlar")    # Turkish
    stressed("kalino", :second_to_last).should eq("kaˈlino")
    stressed("matematyka", :second_to_last).should eq("matemaˈtyka") # Polish
    stressed("kalinota", :third_to_last).should eq("kaˈlinota")
    stressed("kapatra", :last).should eq("kapaˈtra")
  end

  it "falls on the first syllable of words that are too short" do
    stressed("talo", :third_to_last).should eq("ˈtalo")
    stressed("tan", :second_to_last).should eq("ˈtan")
    stressed("pst", :last).should eq("pst")
  end

  it "finds the syllable of a stem in its forms" do
    followed("kalino", 1, "kalinota").should eq(1)
    followed("kalino", 1, "gekalino").should eq(2)
    followed("kalino", 2, "kalinen").should eq(2) # another vowel took its place
    followed("man", 0, "men").should eq(0)
    followed("talo", 1, "tali").should eq(1)
    followed("talo", 1, "tal").should eq(0)
    followed("katab", 1, "kutib").should eq(1)
  end

  it "gives up when little of the stem is left" do
    followed("kalino", 1, "ute").should be_nil
    followed("talo", 0, "pst").should be_nil
  end
end
