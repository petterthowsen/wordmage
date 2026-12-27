require "./IPA/ipa"

module WordMage
  # Defines syllable structure patterns with constraints and hiatus generation.
  #
  # SyllableTemplate specifies how syllables should be constructed using pattern
  # strings like "CV" (consonant-vowel), "CVC" (consonant-vowel-consonant), etc.
  # Supports hiatus (vowel sequences), custom phoneme groups, and validation constraints.
  #
  # ## Pattern Symbols
  # - `C`: Consonant
  # - `V`: Vowel (may become VV with hiatus)
  # - Custom symbols: Any character defined in PhonemeSet custom groups (e.g., 'F' for fricatives)
  #
  # ## Example
  # ```crystal
  # # Basic patterns
  # template = SyllableTemplate.new("CCV", ["rr"], hiatus_probability: 0.3_f32)
  # syllable = template.generate(phoneme_set, :initial)  # ["p", "r", "a", "e"]
  #
  # # Custom patterns (after defining custom groups in PhonemeSet)
  # template = SyllableTemplate.new("FVC")  # Fricative-Vowel-Consonant
  # syllable = template.generate(phoneme_set, :initial)  # ["f", "a", "k"]
  # ```
  class SyllableTemplate
    # Syllables to try before giving up on the constraints
    MAX_ATTEMPTS = 50

    property pattern : String
    property constraints : Array(String)
    property hiatus_probability : Float32
    property gemination_probability : Float32?
    property vowel_lengthening_probability : Float32?
    property position_weights : Hash(Symbol, Float32)
    property allowed_clusters : Array(String)?
    property allowed_coda_clusters : Array(String)?
    property probability : Float32

    # Creates a new syllable template.
    #
    # ## Parameters
    # - `pattern`: Pattern string (e.g., "CV", "CVC", "CCV", "CVCC")
    # - `constraints`: Regex patterns that syllables must NOT match
    # - `hiatus_probability`: Chance (0.0-1.0) that V becomes VV
    # - `gemination_probability`: Consonant doubling in this template, as a share (0.0-1.0) of
    #   the generator's own probability. 0 means never, `nil` (default) the generator's value
    # - `vowel_lengthening_probability`: The same for vowel doubling
    # - `position_weights`: Weights for using this template at different positions
    # - `allowed_clusters`: Clusters allowed at the start of the syllable (optional), in
    #   romanized form or IPA. See `RomanizationMap#read_all` for how they are read
    # - `allowed_coda_clusters`: The same for the end of the syllable
    # - `probability`: Relative weight for selecting this template (default 1.0)
    def initialize(@pattern : String, @constraints : Array(String) = [] of String, @hiatus_probability : Float32 = 0.0_f32, @gemination_probability : Float32? = nil, @vowel_lengthening_probability : Float32? = nil, @position_weights : Hash(Symbol, Float32) = Hash(Symbol, Float32).new, @allowed_clusters : Array(String)? = nil, @allowed_coda_clusters : Array(String)? = nil, @probability : Float32 = 1.0_f32)
    end

    # How likely the template is at a position, or nil if it doesn't say. The syllable of a
    # one-syllable word is `:single`, and counts as `:initial` for templates without a weight for it.
    def weight_at(position : Symbol) : Float32?
      @position_weights[position]? || (@position_weights[:initial]? if position == :single)
    end

    # Generates a syllable using this template.
    #
    # ## Parameters
    # - `phonemes`: PhonemeSet to sample from
    # - `position`: Syllable position (`:initial`, `:medial`, `:final`)
    # - `romanizer`: Optional romanization map for reading clusters written in romanized form
    #
    # ## Returns
    # Array of phoneme strings forming the syllable
    #
    # ## Note
    # Tries again when the constraints reject a syllable. When they reject all of
    # `MAX_ATTEMPTS`, clusters are reduced to a single consonant.
    def generate(phonemes : PhonemeSet, position : Symbol, romanizer : RomanizationMap? = nil) : Array(String)
      MAX_ATTEMPTS.times do
        syllable = build(phonemes, position, romanizer)
        return syllable if validate(syllable)
      end
      build(phonemes, position, romanizer, simplified: true)
    end

    # The sounds one pattern symbol can give
    private record Slot, symbol : Char, sounds : Array(String), vowel : Bool, hiatus : Bool = false

    private def build(phonemes : PhonemeSet, position : Symbol, romanizer : RomanizationMap?, simplified = false) : Array(String)
      slots = slots(phonemes, position)
      syllable = [] of String
      index = 0

      while index < slots.size
        slot = slots[index]
        if slot.vowel
          syllable.concat(pick_vowels(slot, phonemes, simplified))
          index += 1
          next
        end

        run = slots[index..].take_while { |s| !s.vowel }
        clusters = if index == 0
                     @allowed_clusters
                   elsif index + run.size == slots.size
                     @allowed_coda_clusters
                   else
                     [] of String # Neither list is about the middle of a syllable
                   end
        syllable.concat(simplified ? pick_single(run, phonemes) : pick_consonants(run, clusters, phonemes, romanizer))
        index += run.size
      end

      syllable
    end

    # The slots of the pattern. A symbol without any sounds at this position is left out.
    private def slots(phonemes : PhonemeSet, position : Symbol) : Array(Slot)
      slots = @pattern.chars.map do |symbol|
        case symbol
        when 'C' then Slot.new(symbol, phonemes.get_consonants(position), vowel: false)
        when 'V' then Slot.new(symbol, phonemes.get_vowels(position), vowel: true, hiatus: true)
        else
          raise "Unknown pattern symbol '#{symbol}'" unless phonemes.has_custom_group?(symbol)
          custom_slot(symbol, phonemes.get_custom_group(symbol, position), phonemes)
        end
      end
      slots.reject(&.sounds.empty?)
    end

    # A group with both vowels and consonants becomes one or the other, by the weights of its sounds.
    private def custom_slot(symbol : Char, sounds : Array(String), phonemes : PhonemeSet) : Slot
      vowels, consonants = sounds.partition { |sound| phonemes.is_vowel?(sound) }
      return Slot.new(symbol, sounds, vowel: false) if vowels.empty?
      return Slot.new(symbol, sounds, vowel: true, hiatus: true) if consonants.empty?

      picked = phonemes.weighted_sample(sounds)
      if vowels.includes?(picked)
        Slot.new(symbol, [picked], vowel: true)
      else
        Slot.new(symbol, consonants, vowel: false)
      end
    end

    # One vowel, or two different ones for a hiatus
    private def pick_vowels(slot : Slot, phonemes : PhonemeSet, simplified : Bool) : Array(String)
      vowel = phonemes.weighted_sample(slot.sounds)
      return [vowel] if simplified || !slot.hiatus || !allows_hiatus? || Random.rand >= @hiatus_probability

      others = slot.sounds.reject(vowel)
      [vowel, phonemes.weighted_sample(others.empty? ? slot.sounds : others)]
    end

    # Picks the sounds for neighbouring consonant slots.
    #
    # Slots that are all `C` take any allowed cluster made of `C` sounds, whatever its
    # length, or a single consonant when there is none. With a custom group among the
    # slots, a cluster has to fit them one by one. When none does, the pattern itself says
    # which sounds go together, so any combination is allowed.
    private def pick_consonants(run : Array(Slot), clusters : Array(String)?, phonemes : PhonemeSet, romanizer : RomanizationMap?) : Array(String)
      return pick_single(run, phonemes) if run.size == 1

      only_c = run.all?(&.symbol.== 'C')
      return pick_different(run, phonemes) if only_c && clusters.nil?

      fitting = fitting_clusters(run, clusters || [] of String, only_c, phonemes, romanizer)
      if !fitting.empty?
        weighted_cluster(fitting, phonemes.symbol_weights) || pick_single(run, phonemes)
      elsif only_c
        pick_single(run, phonemes)
      else
        pick_freely(run, clusters, phonemes, romanizer)
      end
    end

    private def fitting_clusters(run : Array(Slot), clusters : Array(String), only_c : Bool, phonemes : PhonemeSet, romanizer : RomanizationMap?) : Array(Array(String))
      return [] of Array(String) if clusters.empty?

      consonants = phonemes.consonant_symbols.concat(run.flat_map(&.sounds))
      sounds = (romanizer || RomanizationMap.new).read_all(clusters, consonants)
      sounds.select do |cluster|
        if only_c
          !cluster.empty? && cluster.all? { |sound| run.first.sounds.includes?(sound) }
        else
          cluster.size == run.size && cluster.zip(run).all? { |sound, slot| slot.sounds.includes?(sound) }
        end
      end
    end

    # A single consonant that one of the slots can give
    private def pick_single(run : Array(Slot), phonemes : PhonemeSet) : Array(String)
      [phonemes.weighted_sample(run.flat_map(&.sounds).uniq)]
    end

    # Different consonants for slots that are all `C`, when there is no list of clusters
    private def pick_different(run : Array(Slot), phonemes : PhonemeSet) : Array(String)
      consonants = run.first.sounds
      return pick_single(run, phonemes) if consonants.size < run.size

      Array.new(run.size) do
        phonemes.weighted_sample(consonants).tap { |picked| consonants = consonants.reject(picked) }
      end
    end

    # One sound for each slot. `CC` next to a custom group still follows the rules for `CC`.
    # The same sound never comes twice in a row, since doubling has its own setting. A slot
    # that has no other sound to give is left out.
    private def pick_freely(run : Array(Slot), clusters : Array(String)?, phonemes : PhonemeSet, romanizer : RomanizationMap?) : Array(String)
      picked = [] of String
      run.slice_when { |a, b| a.symbol != 'C' || b.symbol != 'C' }.each do |slots|
        if slots.size > 1
          cluster = pick_consonants(slots, clusters, phonemes, romanizer)
          picked.concat(cluster.first == picked.last? ? cluster.skip(1) : cluster)
        else
          sounds = possible_sounds(slots.first.sounds, phonemes).reject { |sound| sound == picked.last? }
          picked << phonemes.weighted_sample(sounds) unless sounds.empty?
        end
      end
      picked
    end

    # Leaves out sounds with weight 0, unless all of them have it
    private def possible_sounds(sounds : Array(String), phonemes : PhonemeSet) : Array(String)
      weights = phonemes.symbol_weights
      possible = sounds.reject { |sound| weights[sound]? == 0 }
      possible.empty? ? sounds : possible
    end

    # Weighs each cluster by the geometric mean of its phonemes' weights, so long clusters
    # aren't penalised. Returns nil when every cluster has a phoneme with weight 0.
    private def weighted_cluster(clusters : Array(Array(String)), weights : Hash(String, Float32)) : Array(String)?
      return nil if clusters.empty?
      return clusters.sample if weights.empty?

      cluster_weights = clusters.map do |cluster|
        cluster.product { |phoneme| (weights[phoneme]? || 1.0_f32).to_f64 } ** (1.0 / cluster.size)
      end
      target = Random.rand * cluster_weights.sum
      clusters.each_with_index do |cluster, i|
        target -= cluster_weights[i]
        return cluster if target < 0
      end
      nil
    end

    # Checks if this template can generate hiatus (vowel sequences).
    #
    # ## Returns
    # `true` if hiatus_probability > 0, `false` otherwise
    def allows_hiatus? : Bool
      @hiatus_probability > 0.0_f32
    end

    # Validates a syllable against constraints.
    #
    # ## Parameters
    # - `syllable`: Array of phonemes to validate
    #
    # ## Returns
    # `true` if syllable passes all constraints, `false` otherwise
    def validate(syllable : Array(String)) : Bool
      sequence = syllable.join
      @constraints.none? { |pattern| sequence.matches?(Regex.new(pattern)) }
    end
  end
end
