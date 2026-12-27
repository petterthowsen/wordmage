require "./ipa"

module WordMage::IPA
  # What is known about a sound from its symbol: a sound of `BasicPhonemes`, and the marks on it.
  #
  # ## Example
  # ```crystal
  # Features.new("tʰ").has?("aspirated")  # true
  # Features.new("k").with(["voiced"])    # "g"
  # Features.new("k").with(["rounded"])   # nil, there is no such sound
  # ```
  struct Features
    # Names of features that are marks on a symbol
    MARKS = {
      "long"        => 'ː',
      "nasalized"   => '\u0303',
      "aspirated"   => 'ʰ',
      "palatalized" => 'ʲ',
      "labialized"  => 'ʷ',
      "velarized"   => 'ˠ',
      "syllabic"    => '\u0329',
      "ejective"    => 'ʼ',
    }

    PLACES = {
      "bilabial" => Place::Bilabial, "labiodental" => Place::Labiodental, "dental" => Place::Dental,
      "alveolar" => Place::Alveolar, "postalveolar" => Place::Postalveolar, "retroflex" => Place::Retroflex,
      "palatal" => Place::Palatal, "velar" => Place::Velar, "uvular" => Place::Uvular,
      "pharyngeal" => Place::Pharyngeal, "glottal" => Place::Glottal,
    }

    # {manner, whether it is an affricate, whether it is lateral}
    MANNERS = {
      "stop" => {Manner::Plosive, false, false}, "affricate" => {Manner::Plosive, true, false},
      "nasal" => {Manner::Nasal, false, false}, "trill" => {Manner::Trill, false, false},
      "tap" => {Manner::Tap, false, false}, "fricative" => {Manner::Fricative, false, false},
      "approximant" => {Manner::Approximant, false, false}, "lateral" => {Manner::LateralApproximant, false, true},
    }

    # From the most usual height to the least
    HEIGHTS = {
      "high" => [VowelHeight::FullClose, VowelHeight::NearClose],
      "mid"  => [VowelHeight::CloseMid, VowelHeight::OpenMid, VowelHeight::Mid],
      "low"  => [VowelHeight::FullOpen, VowelHeight::NearOpen],
    }

    BACKNESSES = {
      "front"   => [VowelBackness::FullFront, VowelBackness::NearFront],
      "central" => [VowelBackness::Central],
      "back"    => [VowelBackness::FullBack, VowelBackness::NearBack],
    }

    # Other names, and names for the opposite of a feature
    SYNONYMS = {
      "plosive" => "stop", "close" => "high", "open" => "low", "flap" => "tap", "unvoiced" => "voiceless",
      "voiceless" => "-voiced", "unrounded" => "-rounded", "short" => "-long", "unaspirated" => "-aspirated",
    }

    # Features that sounds can have, but can't be given
    KINDS = %w(vowel consonant obstruent sonorant sibilant liquid glide labial implosive click)

    NAMES = KINDS + %w(voiced rounded) + MARKS.keys + PLACES.keys + MANNERS.keys + HEIGHTS.keys + BACKNESSES.keys + SYNONYMS.keys

    SIBILANTS = %w(s z ʃ ʒ ʂ ʐ ɕ ʑ ts dz tʃ dʒ tɕ dʑ ʈʂ ɖʐ).to_set

    # A symbol in the one form that is compared: "t͡ʃ" and "tʃ" are the same, and so are the two g's
    def self.key(symbol : String) : String
      return symbol if symbol.ascii_only?
      symbol.unicode_normalize(:nfd).delete { |char| char.in?('\u0361', '\u035C') }.tr("ɡ", "g")
    end

    BY_KEY = BasicPhonemes.each_with_object({} of String => Phoneme) { |phoneme, known| known[key(phoneme.symbol)] ||= phoneme }

    # The name without a sign or synonym, and whether the feature is wanted. Nil for unknown names.
    def self.read(name : String) : {String, Bool}?
      wanted = !name.starts_with?('-')
      plain = name.lchop('-').lchop('+')
      return unless NAMES.includes?(plain)
      if other = SYNONYMS[plain]?
        wanted = !wanted if other.starts_with?('-')
        plain = other.lchop('-')
      end
      {plain, wanted}
    end

    # /a/ counts as central. Its place in the chart is in front, but few languages treat it so,
    # and rules about front vowels aren't meant for it.
    private def backness(vowel : Vowel) : VowelBackness
      vowel.symbol == "a" ? VowelBackness::Central : vowel.backness
    end

    getter symbol : String
    getter phoneme : Phoneme?
    # The marks on the sound that aren't part of its symbol in `BasicPhonemes`
    getter marks : Array(Char)

    def initialize(@symbol : String)
      @key = Features.key(@symbol)
      if @phoneme = BY_KEY[@key]?
        @marks = [] of Char
      else
        @marks = @key.chars.select { |char| char.mark? || LengthAndModifiers.includes?(char) || char == 'ʼ' }
        @phoneme = BY_KEY[@key.delete { |char| @marks.includes?(char) }]?
      end
    end

    # Whether the sound has a feature, written as for `read`. False for an unknown feature.
    def has?(name : String) : Bool
      return false unless read = Features.read(name)
      feature, wanted = read
      # A vowel isn't "voiceless", and an unknown sound is nothing
      return false if !wanted && !can_have?(feature)
      plain?(feature) == wanted
    end

    # The sound with other features, or nil if there is none or a feature can't be given.
    # What isn't mentioned stays, except that sounds such as nasals are always voiced.
    def with(names : Array(String)) : String?
      changes = names.map { |name| Features.read(name) || return }
      return if changes.any? { |(feature, wanted)| KINDS.includes?(feature) || (!wanted && !(MARKS.has_key?(feature) || feature.in?("voiced", "rounded", "nasal"))) }

      marks, others = changes.partition { |(feature, _)| mark?(feature) }
      result = case phoneme = @phoneme
               when Consonant then changed(phoneme, others)
               when Vowel     then changed(phoneme, others)
               end
      return unless result
      kept = @marks.dup
      marks.each do |(feature, wanted)|
        char = MARKS[feature == "nasal" ? "nasalized" : feature]
        kept.delete(char)
        kept << char if wanted
      end
      # Marks above and below a letter go before those that follow it
      above, after = kept.partition(&.mark?)
      (result + above.join + after.join).unicode_normalize
    end

    private def mark?(feature : String) : Bool
      MARKS.has_key?(feature) || (feature == "nasal" && @phoneme.is_a?(Vowel))
    end

    private def can_have?(feature : String) : Bool
      case feature
      when "voiced"                                   then @phoneme.is_a?(Consonant)
      when "rounded", "high", "mid", "low", "front", "central", "back" then @phoneme.is_a?(Vowel)
      else                                                 true
      end
    end

    private def plain?(feature : String) : Bool
      case feature
      when "vowel"     then vowel?
      when "consonant" then !vowel? && @key.each_char.any?(&.letter?)
      when "long"      then @marks.any?(&.in?('ː', 'ˑ'))
      when "nasalized" then @marks.includes?(MARKS["nasalized"])
      when "ejective"  then @marks.includes?('ʼ') || ((sound = @phoneme).is_a?(Consonant) && sound.ejective)
      when "syllabic"  then vowel? || @marks.any?(&.in?('\u0329', '\u030D'))
      else
        if mark = MARKS[feature]?
          return @marks.includes?(mark)
        end
        case sound = @phoneme
        when Consonant then consonant?(sound, feature)
        when Vowel     then vowel?(sound, feature)
        else                false
        end
      end
    end

    private def vowel? : Bool
      @phoneme.is_a?(Vowel) || (@phoneme.nil? && Utils.is_vowel?(@symbol))
    end

    private def consonant?(sound : Consonant, feature : String) : Bool
      if place = PLACES[feature]?
        return sound.place == place
      end
      case feature
      when "voiced"      then sound.voiced && !@marks.includes?('\u0325')
      when "stop"        then sound.manner.plosive? && !sound.affricate
      when "affricate"   then sound.affricate
      when "nasal"       then sound.manner.nasal?
      when "trill"       then sound.manner.trill?
      when "tap"         then sound.manner.tap?
      when "fricative"   then sound.manner.fricative? || sound.manner.lateral_fricative?
      when "approximant" then sound.manner.approximant? || sound.manner.lateral_approximant?
      when "lateral"     then sound.lateral
      when "click"       then sound.manner.click?
      when "implosive"   then sound.implosive
      when "sonorant"    then !obstruent?(sound)
      when "obstruent"   then obstruent?(sound)
      when "sibilant"    then SIBILANTS.includes?(Features.key(sound.symbol))
      when "glide"       then sound.symbol.in?("j", "w", "ɥ", "ɰ")
      when "liquid"      then sound.manner.trill? || sound.manner.tap? || sound.manner.lateral_approximant? || sound.symbol.in?("ɹ", "ɻ")
      when "labial"      then sound.place.in?(Place::Bilabial, Place::Labiodental, Place::LabialVelar, Place::LabialPalatal)
      else                    false
      end
    end

    private def obstruent?(sound : Consonant) : Bool
      sound.manner.in?(Manner::Plosive, Manner::Fricative, Manner::LateralFricative, Manner::Click)
    end

    private def vowel?(sound : Vowel, feature : String) : Bool
      case feature
      when "voiced", "sonorant" then true
      when "rounded"            then sound.rounded
      when "nasal"              then @marks.includes?(MARKS["nasalized"])
      when "high"               then sound.height.in?(VowelHeight::FullClose, VowelHeight::NearClose)
      when "mid"                then sound.height.in?(VowelHeight::CloseMid, VowelHeight::Mid, VowelHeight::OpenMid)
      when "low"                then sound.height.in?(VowelHeight::FullOpen, VowelHeight::NearOpen)
      when "front"              then BACKNESSES[feature].includes?(backness(sound))
      when "central"            then BACKNESSES[feature].includes?(backness(sound))
      when "back"               then BACKNESSES[feature].includes?(backness(sound))
      else                           false
      end
    end

    # The consonant with the same place, manner and voice but for the changes
    private def changed(sound : Consonant, changes : Array({String, Bool})) : String?
      place, voiced = sound.place, sound.voiced
      kind = {sound.manner, sound.affricate, sound.lateral}
      ejective, implosive = sound.ejective, sound.implosive
      voice_wanted = false
      changes.each do |(feature, wanted)|
        if new_place = PLACES[feature]?
          place = new_place
        elsif manner = MANNERS[feature]?
          return unless wanted
          kind = manner
          ejective = implosive = false
        elsif feature == "voiced"
          voiced = wanted
          voice_wanted = true
          ejective = implosive = false
        else
          return
        end
      end
      return sound.symbol if changes.empty?

      found = BasicPhonemes.select(Consonant).select do |other|
        other.place == place && {other.manner, other.affricate, other.lateral} == kind && other.ejective == ejective && other.implosive == implosive
      end
      exact = found.find { |other| other.voiced == voiced }
      exact ||= found.first? unless voice_wanted || kind[0].in?(Manner::Plosive, Manner::Fricative)
      exact.try(&.symbol)
    end

    # The nearest vowel with the changes. Rounding only changes if asked for.
    private def changed(sound : Vowel, changes : Array({String, Bool})) : String?
      heights = [sound.height]
      backnesses = [backness(sound)]
      rounded = sound.rounded
      changes.each do |(feature, wanted)|
        if height = HEIGHTS[feature]?
          return unless wanted
          heights = height unless height.includes?(sound.height)
        elsif places = BACKNESSES[feature]?
          return unless wanted
          backnesses = places unless places.includes?(backness(sound))
        elsif feature == "rounded"
          rounded = wanted
        else
          return
        end
      end
      return sound.symbol if changes.empty?

      found = BasicPhonemes.select(Vowel).select { |other| other.rounded == rounded }
      # Neighbouring heights count too, since not every place has a vowel of every height
      nearest = found.min_by? do |other|
        (heights.index(other.height) || 10 * heights.min_of { |height| (height.value - other.height.value).abs }) +
          (backnesses.index(backness(other)) || 100 * backnesses.min_of { |place| (place.value - backness(other).value).abs })
      end
      return unless nearest
      fits = heights.any? { |height| (height.value - nearest.height.value).abs <= 1 } &&
             backnesses.any? { |place| (place.value - backness(nearest).value).abs <= 1 }
      nearest.symbol if fits
    end
  end
end
