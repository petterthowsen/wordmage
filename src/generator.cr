require "./word_analyzer"

module WordMage
  # Defines the generation mode for word creation.
  #
  # - **Random**: Generate words randomly using the phoneme and template rules
  # - **Sequential**: Generate all possible word combinations systematically
  # - **WeightedRandom**: Like Random but respects phoneme weights
  enum GenerationMode
    Random
    Sequential
    WeightedRandom
  end

  # Raised when no word can meet the configured constraints.
  class GenerationError < Exception
  end

  # Main word generation engine that combines all components.
  #
  # Generator is the central class that orchestrates word creation using
  # PhonemeSet, WordSpec, SyllableTemplates, and RomanizationMap. It supports
  # multiple generation modes and handles constraint validation.
  #
  # ## Example
  # ```crystal
  # generator = Generator.new(
  #   phoneme_set: phonemes,
  #   word_spec: word_spec,
  #   romanizer: romanizer,
  #   mode: GenerationMode::Random
  # )
  # word = generator.generate
  # batch = generator.generate_batch(10)
  # ```
  class Generator
    # Candidate words to try before giving up with a GenerationError
    MAX_ATTEMPTS = 200

    # Complexity cost of closing a syllable with a single consonant
    SIMPLE_CODA_COST = 1.0_f32

    property phoneme_set : PhonemeSet
    property word_spec : WordSpec
    property romanizer : RomanizationMap
    property mode : GenerationMode
    property max_words : Int32
    property complexity_budget : Int32?
    property hiatus_escalation_factor : Float32 = 1.0
    property vowel_harmony : VowelHarmony?
    property gemination_probability : Float32 = 0.0
    property vowel_lengthening_probability : Float32 = 0.0
    property phoneme_transitions : Hash(String, Hash(String, Float32)) = Hash(String, Hash(String, Float32)).new
    property transition_weight_factor : Float32 = 1.0
    property positional_frequencies : Hash(String, Hash(String, Float32)) = Hash(String, Hash(String, Float32)).new
    property gemination_patterns : Hash(String, Float32) = Hash(String, Float32).new
    property vowel_lengthening_patterns : Hash(String, Float32) = Hash(String, Float32).new
    
    # Configurable complexity costs
    property cluster_cost : Float32 = 3.0_f32
    property hiatus_cost : Float32 = 2.0_f32
    property complex_coda_cost : Float32 = 2.0_f32
    property gemination_cost : Float32 = 3.0_f32
    property vowel_lengthening_cost : Float32 = 1.0_f32

    @sequential_state : Hash(String, Int32)?

    # Creates a new Generator.
    #
    # ## Parameters
    # - `phoneme_set`: PhonemeSet containing available consonants and vowels
    # - `word_spec`: WordSpec defining generation requirements
    # - `romanizer`: RomanizationMap for converting phonemes to text
    # - `mode`: GenerationMode (Random, Sequential, or WeightedRandom)
    # - `max_words`: Maximum words for sequential mode (default: 1000)
    # - `complexity_budget`: Optional complexity budget for melodic control
    # - `hiatus_escalation_factor`: Multiplier for hiatus cost as more appear (default: 1.5)
    # - `vowel_harmony`: Optional vowel harmony rules
    # - `gemination_probability`: Probability (0.0-1.0) of consonant gemination (default: 0.0)
    # - `vowel_lengthening_probability`: Probability (0.0-1.0) of vowel lengthening (default: 0.0)
    # - `phoneme_transitions`: Hash mapping phoneme transitions to their frequencies
    # - `transition_weight_factor`: Weight factor for transition probabilities (default: 1.0)
    # - `positional_frequencies`: Hash mapping phonemes to their positional frequency distributions
    # - `gemination_patterns`: Hash mapping gemination patterns to their frequencies
    # - `vowel_lengthening_patterns`: Hash mapping vowel lengthening patterns to their frequencies
    # - `cluster_cost`: Cost per consonant cluster (default: 3.0)
    # - `hiatus_cost`: Cost per hiatus sequence (default: 2.0)
    # - `complex_coda_cost`: Cost per complex coda (default: 2.0)
    # - `gemination_cost`: Cost per gemination (default: 3.0)
    # - `vowel_lengthening_cost`: Cost per vowel lengthening (default: 1.0)
    def initialize(@phoneme_set : PhonemeSet, @word_spec : WordSpec, @romanizer : RomanizationMap, @mode : GenerationMode, @max_words : Int32 = 1000, @complexity_budget : Int32? = nil, @hiatus_escalation_factor : Float32 = 1.5_f32, @vowel_harmony : VowelHarmony? = nil, @gemination_probability : Float32 = 0.0_f32, @vowel_lengthening_probability : Float32 = 0.0_f32, @phoneme_transitions : Hash(String, Hash(String, Float32)) = Hash(String, Hash(String, Float32)).new, @transition_weight_factor : Float32 = 1.0_f32, @positional_frequencies : Hash(String, Hash(String, Float32)) = Hash(String, Hash(String, Float32)).new, @gemination_patterns : Hash(String, Float32) = Hash(String, Float32).new, @vowel_lengthening_patterns : Hash(String, Float32) = Hash(String, Float32).new, @cluster_cost : Float32 = 3.0_f32, @hiatus_cost : Float32 = 2.0_f32, @complex_coda_cost : Float32 = 2.0_f32, @gemination_cost : Float32 = 3.0_f32, @vowel_lengthening_cost : Float32 = 1.0_f32)
      @sequential_state = nil
    end

    # Generates a single word according to the current mode.
    #
    # ## Returns
    # A romanized word string
    #
    # ## Raises
    # Raises if sequential mode has no more words available
    def generate : String
      case @mode
      when .sequential?
        next_sequential || raise "No more sequential words available"
      else
        generate_random
      end
    end

    # Generates a word with a specific syllable count.
    #
    # ## Parameters
    # - `syllable_count`: Exact number of syllables to generate
    #
    # ## Returns
    # A romanized word string with the specified syllable count
    def generate(syllable_count : Int32) : String
      generate_random_with_syllable_count(syllable_count)
    end

    # Generates a word with syllable count from a range.
    #
    # ## Parameters  
    # - `min_syllables`: Minimum syllable count
    # - `max_syllables`: Maximum syllable count
    #
    # ## Returns
    # A romanized word string with syllables in the specified range
    def generate(min_syllables : Int32, max_syllables : Int32) : String
      syllable_count = Random.rand(min_syllables..max_syllables)
      generate_random_with_syllable_count(syllable_count)
    end

    # Generates a word with a specific starting type.
    #
    # ## Parameters
    # - `starting_type`: Either `:vowel` or `:consonant`
    #
    # ## Returns
    # A romanized word string starting with the specified phoneme type
    def generate(starting_type : Symbol) : String
      generate_with_starting_type(starting_type)
    end

    # Generates a word with both syllable count and starting type.
    #
    # ## Parameters
    # - `syllable_count`: Exact number of syllables
    # - `starting_type`: Either `:vowel` or `:consonant`
    #
    # ## Returns  
    # A romanized word string with specified syllables and starting type
    def generate(syllable_count : Int32, starting_type : Symbol) : String
      generate_with_syllable_count_and_starting_type(syllable_count, starting_type)
    end

    # Generates multiple words.
    #
    # ## Parameters
    # - `count`: Number of words to generate
    #
    # ## Returns
    # Array of romanized word strings
    def generate_batch(count : Int32) : Array(String)
      (1..count).map { generate }
    end

    # Gets the next word in sequential mode.
    #
    # ## Returns
    # Next word string, or `nil` if no more words available
    #
    # ## Note
    # Only works in Sequential mode. Call `reset_sequential` to start over.
    def next_sequential : String?
      init_sequential_state if @sequential_state.nil?
      
      state = @sequential_state.not_nil!
      return nil if state["current_count"] >= @max_words

      word = generate_sequential_word(state["current_combination"])
      state["current_combination"] += 1
      state["current_count"] += 1

      word
    end

    # Resets sequential generation to start from the beginning.
    #
    # ## Note
    # Only affects Sequential mode. Has no effect in other modes.
    def reset_sequential
      @sequential_state = nil
    end

    private def generate_random : String
      generate_random_with_syllable_count(pick_syllable_count)
    end

    private def generate_random_with_syllable_count(syllable_count : Int32) : String
      generate_with_syllable_count_and_starting_type(syllable_count, @word_spec.starting_type)
    end

    # Generates a syllable, taking the phonemes before it into account when
    # there are transitions or vowel harmony rules to apply.
    private def generate_syllable(template : SyllableTemplate, position : Symbol, previous : Array(String)) : Array(String)
      harmony = @vowel_harmony.try { |h| h.active? ? h : nil }
      phoneme_set = if previous.empty? || (@phoneme_transitions.empty? && harmony.nil?)
                      @phoneme_set
                    else
                      context_aware_phoneme_set(previous, harmony)
                    end

      template.generate(phoneme_set, position, @romanizer)
    end

    # Copies the phoneme set with weights adjusted for the preceding phonemes.
    private def context_aware_phoneme_set(previous : Array(String), harmony : VowelHarmony?) : PhonemeSet
      enhanced_set = PhonemeSet.new(@phoneme_set.consonants.to_a, @phoneme_set.vowels.to_a)
      @phoneme_set.custom_groups.each do |symbol, phonemes|
        enhanced_set.add_custom_group(symbol, phonemes.to_a)
      end
      enhanced_set.position_rules = @phoneme_set.position_rules
      enhanced_set.weights = @phoneme_set.weights.dup

      # Boost the phonemes that tend to follow the last one
      @phoneme_transitions[previous.last]?.try &.each do |next_phoneme, frequency|
        if phoneme = enhanced_set.get_phoneme_by_symbol(next_phoneme)
          current_weight = enhanced_set.weights[phoneme]? || 1.0_f32
          enhanced_set.add_weight(phoneme, current_weight + frequency * @transition_weight_factor)
        end
      end

      # Scale vowels by how well they harmonise with the last vowel
      last_vowel = previous.reverse.find { |p| @phoneme_set.is_vowel?(p) }
      if harmony && last_vowel
        phonemes = @phoneme_set.vowels.to_a + @phoneme_set.custom_groups.values.flat_map(&.to_a)
        phonemes.uniq.each do |phoneme|
          next unless @phoneme_set.is_vowel?(phoneme.symbol)
          current_weight = enhanced_set.weights[phoneme]? || 1.0_f32
          enhanced_set.add_weight(phoneme, current_weight * harmony.get_transition_weight(last_vowel, phoneme.symbol))
        end
      end

      enhanced_set
    end

    private def generate_with_starting_type(starting_type : Symbol) : String
      generate_with_syllable_count_and_starting_type(pick_syllable_count, starting_type)
    end

    # Picks a syllable count, raised if needed (within the allowed range) so the
    # required prefix and suffix fit.
    private def pick_syllable_count : Int32
      required = count_nuclei(@word_spec.get_required_prefix(@romanizer)) +
                 count_nuclei(@word_spec.get_required_suffix(@romanizer))
      count = @word_spec.generate_syllable_count
      Math.max(count, Math.min(required, @word_spec.syllable_count.max))
    end

    # Generates one word that meets every constraint, or raises GenerationError.
    private def generate_with_syllable_count_and_starting_type(syllable_count : Int32, starting_type : Symbol?) : String
      prefix = @word_spec.get_required_prefix(@romanizer)
      suffix = @word_spec.get_required_suffix(@romanizer)

      if count_nuclei(prefix) + count_nuclei(suffix) <= syllable_count
        MAX_ATTEMPTS.times do |attempt|
          syllables = build_syllables(syllable_count, prefix, suffix)
          phonemes = syllables.flatten

          if template_feature?(syllables, @gemination_probability, &.gemination_probability)
            phonemes = apply_gemination_with_templates(phonemes, syllables)
          end
          if template_feature?(syllables, @vowel_lengthening_probability, &.vowel_lengthening_probability)
            phonemes = apply_vowel_lengthening_with_templates(phonemes, syllables)
          end

          next unless valid_word?(phonemes, syllables, starting_type)
          # Adjacent vowels can be read as one syllable or two. Prefer words where the
          # count is clear, but accept others rather than fail.
          next if attempt < MAX_ATTEMPTS // 2 && !clear_syllable_count?(phonemes)

          return @romanizer.romanize(phonemes)
        end
      end

      raise GenerationError.new(failure_message(syllable_count, starting_type))
    end

    private def template_feature?(syllables : Array(Array(String)), global : Float32, & : SyllableTemplate -> Float32) : Bool
      global > 0.0 || syllables.any? do |syllable|
        template = get_template_for_syllable(syllable)
        !template.nil? && (yield template) > 0.0
      end
    end

    private def valid_word?(phonemes : Array(String), syllables : Array(Array(String)), starting_type : Symbol?) : Bool
      @word_spec.validate_word(phonemes, @romanizer, @phoneme_set) &&
        matches_starting_type_override?(phonemes, starting_type) &&
        !has_syllable_boundary_gemination?(syllables) &&
        !has_excessive_vowel_sequences?(phonemes) &&
        (@vowel_lengthening_probability > 0.0 || !has_vowel_gemination?(phonemes))
    end

    # With a required prefix or suffix, checks the syllable count as an analyzer hears it
    private def clear_syllable_count?(phonemes : Array(String)) : Bool
      return true unless @word_spec.starts_with || @word_spec.ends_with

      analyzer = WordAnalyzer.new(@romanizer, @phoneme_set.vowel_symbols.to_a)
      count = analyzer.detect_syllables(phonemes).size
      @word_spec.syllable_count.min <= count <= @word_spec.syllable_count.max
    end

    private def failure_message(syllable_count : Int32, starting_type : Symbol?) : String
      parts = ["#{syllable_count} syllable#{"s" unless syllable_count == 1}"]
      parts << "starting with a #{starting_type}" if starting_type
      @word_spec.starts_with.presence.try { |s| parts << "starting with '#{s}'" }
      @word_spec.ends_with.presence.try { |s| parts << "ending with '#{s}'" }
      @word_spec.thematic_vowel.try { |v| parts << "last vowel '#{v}'" }
      parts << "patterns #{@word_spec.syllable_templates.map(&.pattern).uniq.join(", ")}"
      "Could not generate a word with these settings: #{parts.join(", ")}"
    end

    # Builds the syllables of one candidate word.
    #
    # Each vowel group in the prefix or suffix is a syllable of its own, and the
    # rest are generated. A prefix ending in a consonant supplies the onset of the
    # syllable after it, a suffix of only consonants replaces the last coda, and a
    # suffix starting with a vowel gets a generated onset.
    private def build_syllables(syllable_count : Int32, prefix : Array(String), suffix : Array(String)) : Array(Array(String))
      prefix_nuclei = count_nuclei(prefix)
      suffix_nuclei = count_nuclei(suffix)
      generated_count = syllable_count - prefix_nuclei - suffix_nuclei
      prefix_supplies_onset = !prefix.empty? && !@phoneme_set.is_vowel?(prefix.last)
      budget = @complexity_budget.try(&.to_f32)

      syllables = [] of Array(String)
      syllables << prefix if prefix_nuclei > 0

      generated_count.times do |i|
        position = syllable_position(prefix_nuclei + i, syllable_count)
        syllable = generate_syllable(select_template_for_budget(position, budget), position, syllables.flatten)

        syllable = without_onset(syllable) if i == 0 && prefix_supplies_onset
        syllable = without_coda(syllable) if i == generated_count - 1 && suffix_nuclei == 0 && !suffix.empty?
        budget = Math.max(0.0_f32, budget - syllable_cost(syllable)) if budget
        syllable = prefix + syllable if i == 0 && prefix_nuclei == 0

        syllables << syllable
      end

      apply_thematic_vowel(syllables) if generated_count > 0 && suffix_nuclei == 0

      if suffix_nuclei > 0
        head = syllables.empty? ? prefix : [] of String
        needs_onset = @phoneme_set.is_vowel?(suffix.first) && !(generated_count == 0 && prefix_supplies_onset)
        if needs_onset
          position = syllable_position(syllable_count - suffix_nuclei, syllable_count)
          syllable = generate_syllable(select_template_for_budget(position, budget), position, syllables.flatten)
          head += onset_of(syllable)
        end
        syllables << head + suffix
      elsif !suffix.empty?
        syllables[-1] += suffix
      elsif generated_count == 0 && !prefix_supplies_onset
        syllable = generate_syllable(select_template_for_budget(:final, budget), :final, [] of String)
        syllables[-1] += coda_of(syllable)
      end

      syllables
    end

    private def syllable_position(index : Int32, syllable_count : Int32) : Symbol
      case index
      when 0                  then :initial
      when syllable_count - 1 then :final
      else                         :medial
      end
    end

    # Puts the required thematic vowel in the last vowel slot.
    private def apply_thematic_vowel(syllables : Array(Array(String))) : Nil
      return unless thematic = @word_spec.thematic_vowel
      return unless vowel = @phoneme_set.get_vowels.find { |v| @romanizer.romanize([v]) == thematic }

      if index = syllables.last.rindex { |p| @phoneme_set.is_vowel?(p) }
        syllables.last[index] = vowel
      end
    end

    # Counts vowel groups, each of which forms one syllable
    private def count_nuclei(phonemes : Array(String)) : Int32
      previous_is_vowel = false
      phonemes.count do |phoneme|
        is_vowel = @phoneme_set.is_vowel?(phoneme)
        starts_nucleus = is_vowel && !previous_is_vowel
        previous_is_vowel = is_vowel
        starts_nucleus
      end
    end

    private def onset_of(syllable : Array(String)) : Array(String)
      syllable.take_while { |p| !@phoneme_set.is_vowel?(p) }
    end

    private def coda_of(syllable : Array(String)) : Array(String)
      syllable.reverse.take_while { |p| !@phoneme_set.is_vowel?(p) }.reverse
    end

    # A syllable without any vowel (such as a syllabic nasal) is left alone.
    private def without_onset(syllable : Array(String)) : Array(String)
      onset = onset_of(syllable)
      onset.size == syllable.size ? syllable : syllable[onset.size..]
    end

    private def without_coda(syllable : Array(String)) : Array(String)
      coda = coda_of(syllable)
      coda.size == syllable.size ? syllable : syllable[0, syllable.size - coda.size]
    end

    # Applies gemination (consonant doubling) to phonemes based on probability.
    #
    # ## Parameters
    # - `phonemes`: Array of phonemes to potentially geminate
    #
    # ## Returns
    # Array of phonemes with potential gemination applied
    private def apply_gemination(phonemes : Array(String)) : Array(String)
      return phonemes if phonemes.size < 2
      
      result = [] of String
      i = 0
      
      while i < phonemes.size
        current_phoneme = phonemes[i]
        result << current_phoneme
        
        # Only geminate consonants that are in valid positions for gemination
        if i < phonemes.size - 1 && 
           can_geminate_at_position?(phonemes, i)
          
          # Calculate gemination probability for this specific consonant
          gemination_prob = calculate_gemination_probability(current_phoneme)
          
          if Random.rand < gemination_prob
            # Add the geminated consonant
            result << current_phoneme
          end
        end
        
        i += 1
      end
      
      result
    end

    # Checks if a consonant can be geminated at the given position.
    # Gemination should only occur:
    # - After a vowel (intervocalic position)
    # - Not at word boundaries
    # - Not when already doubled
    private def can_geminate_at_position?(phonemes : Array(String), position : Int32) : Bool
      current_phoneme = phonemes[position]
      
      # Must be a consonant
      return false if @phoneme_set.is_vowel?(current_phoneme)
      
      # Must not be at the end of the word
      return false if position >= phonemes.size - 1
      
      # Must not be at the beginning of the word
      return false if position == 0
      
      # Previous phoneme must be a vowel (ensures we're not in an onset cluster)
      previous_phoneme = phonemes[position - 1]
      return false unless @phoneme_set.is_vowel?(previous_phoneme)
      
      # Must not already be doubled - check if next phoneme is the same
      return false if phonemes[position + 1] == current_phoneme  # Next is same (avoid triple)
      
      # Check if we're already in a gemination sequence (look ahead for existing doubles)
      if position + 2 < phonemes.size && phonemes[position + 1] == phonemes[position + 2]
        return false  # Don't geminate if next consonant is already doubled
      end
      
      true
    end

    # Calculates the gemination probability for a specific consonant
    private def calculate_gemination_probability(consonant : String) : Float32
      # Base probability from global setting
      base_prob = @gemination_probability
      
      # If we have analysis patterns, use them to boost specific consonants
      if !@gemination_patterns.empty?
        # Look for patterns like "gg", "ll", "nn", etc.
        gemination_pattern = consonant + consonant
        pattern_frequency = @gemination_patterns[gemination_pattern]? || 0.0_f32
        
        # Combine base probability with pattern frequency
        # If pattern frequency is high, boost the probability
        enhanced_prob = base_prob + (pattern_frequency * 2.0_f32)  # Scale up pattern influence
        
        # Clamp to valid probability range
        [enhanced_prob, 1.0_f32].min
      else
        base_prob
      end
    end

    # Applies vowel lengthening (vowel doubling) to phonemes based on probability.
    #
    # ## Parameters
    # - `phonemes`: Array of phonemes to potentially lengthen
    #
    # ## Returns
    # Array of phonemes with potential vowel lengthening applied
    private def apply_vowel_lengthening(phonemes : Array(String)) : Array(String)
      return phonemes if phonemes.size < 1
      
      result = [] of String
      i = 0
      
      while i < phonemes.size
        current_phoneme = phonemes[i]
        result << current_phoneme
        
        # Only lengthen vowels that aren't at the end and aren't already doubled
        if i < phonemes.size - 1 && 
           @phoneme_set.is_vowel?(current_phoneme) && 
           (i == 0 || phonemes[i-1] != current_phoneme) &&  # Not already doubled
           phonemes[i+1] != current_phoneme  # Next isn't same (avoid triple)
          
          # Calculate vowel lengthening probability for this specific vowel
          lengthening_prob = calculate_vowel_lengthening_probability(current_phoneme)
          
          if Random.rand < lengthening_prob
            # Add the lengthened vowel
            result << current_phoneme
          end
        end
        
        i += 1
      end
      
      result
    end

    # Calculates the vowel lengthening probability for a specific vowel
    private def calculate_vowel_lengthening_probability(vowel : String) : Float32
      # Base probability from global setting
      base_prob = @vowel_lengthening_probability
      
      # If we have analysis patterns, use them to boost specific vowels
      if !@vowel_lengthening_patterns.empty?
        # Look for patterns like "aa", "ee", "oo", etc.
        lengthening_pattern = vowel + vowel
        pattern_frequency = @vowel_lengthening_patterns[lengthening_pattern]? || 0.0_f32
        
        # Combine base probability with pattern frequency
        # If pattern frequency is high, boost the probability
        enhanced_prob = base_prob + (pattern_frequency * 2.0_f32)  # Scale up pattern influence
        
        # Clamp to valid probability range
        [enhanced_prob, 1.0_f32].min
      else
        base_prob
      end
    end

    # Gets the template used for a specific syllable (simplified approach)
    private def get_template_for_syllable(syllable : Array(String)) : SyllableTemplate?
      # Find a template that could have generated this syllable
      @word_spec.syllable_templates.find { |t| syllable_matches_template?(syllable, t) }
    end

    # Checks if a syllable could have been generated by a template
    private def syllable_matches_template?(syllable : Array(String), template : SyllableTemplate) : Bool
      # Simplified matching - check if pattern length and structure could match
      pattern = template.pattern
      return false if syllable.empty?
      
      # Count consonants and vowels in syllable
      consonant_count = syllable.count { |p| !@phoneme_set.is_vowel?(p) }
      vowel_count = syllable.count { |p| @phoneme_set.is_vowel?(p) }
      
      # Count expected consonants and vowels in pattern
      expected_c = pattern.count('C')
      expected_v = pattern.count('V')
      
      # Allow for hiatus (VV) and gemination in matching
      consonant_count >= expected_c && vowel_count >= expected_v
    end

    # Apply gemination with template-specific probabilities
    private def apply_gemination_with_templates(phonemes : Array(String), syllables : Array(Array(String))) : Array(String)
      return phonemes if phonemes.size < 2
      
      result = [] of String
      i = 0
      syllable_index = 0
      syllable_position = 0
      while i < phonemes.size
        current_phoneme = phonemes[i]
        result << current_phoneme
        
        # Find which syllable we're in
        current_syllable = syllables[syllable_index]? if syllable_index < syllables.size
        
        # Only geminate consonants that are in valid positions for gemination
        if i < phonemes.size - 1 && 
           can_geminate_at_position?(phonemes, i)
          
          # Get template-specific probability if available
          template = current_syllable ? get_template_for_syllable(current_syllable) : nil
          # Only use template probability if it's explicitly set (> 0), otherwise use 1.0 (pass through global)
          template_prob = (template && template.gemination_probability > 0.0) ? template.gemination_probability : 1.0_f32
          
          # Multiply global probability by template probability
          effective_prob = @gemination_probability * template_prob
          
          # Calculate enhanced probability for this specific consonant
          gemination_prob = calculate_gemination_probability_with_base(current_phoneme, effective_prob)
          
          rand_val = Random.rand
          if rand_val < gemination_prob
            # Add the geminated consonant
            result << current_phoneme
          end
        end
        
        # Update syllable tracking
        syllable_position += 1
        if current_syllable && syllable_position >= current_syllable.size
          syllable_index += 1
          syllable_position = 0
        end
        
        i += 1
      end
      
      result
    end

    # Apply vowel lengthening with template-specific probabilities
    private def apply_vowel_lengthening_with_templates(phonemes : Array(String), syllables : Array(Array(String))) : Array(String)
      return phonemes if phonemes.size < 1
      
      result = [] of String
      i = 0
      syllable_index = 0
      syllable_position = 0
      
      while i < phonemes.size
        current_phoneme = phonemes[i]
        result << current_phoneme
        
        # Find which syllable we're in
        current_syllable = syllables[syllable_index]? if syllable_index < syllables.size
        
        # Only lengthen vowels that aren't at the end and aren't already doubled
        if i < phonemes.size - 1 && 
           @phoneme_set.is_vowel?(current_phoneme) && 
           (i == 0 || phonemes[i-1] != current_phoneme) &&  # Not already doubled
           phonemes[i+1] != current_phoneme  # Next isn't same (avoid triple)
          
          # Get template-specific probability if available
          template = current_syllable ? get_template_for_syllable(current_syllable) : nil
          # Only use template probability if it's explicitly set (> 0), otherwise use 1.0 (pass through global)
          template_prob = (template && template.vowel_lengthening_probability > 0.0) ? template.vowel_lengthening_probability : 1.0_f32
          
          # Multiply global probability by template probability
          effective_prob = @vowel_lengthening_probability * template_prob
          
          # Calculate enhanced probability for this specific vowel
          lengthening_prob = calculate_vowel_lengthening_probability_with_base(current_phoneme, effective_prob)
          
          if Random.rand < lengthening_prob
            # Add the lengthened vowel
            result << current_phoneme
          end
        end
        
        # Update syllable tracking
        syllable_position += 1
        if current_syllable && syllable_position >= current_syllable.size
          syllable_index += 1
          syllable_position = 0
        end
        
        i += 1
      end
      
      result
    end

    # Calculate gemination probability with custom base probability
    private def calculate_gemination_probability_with_base(consonant : String, base_prob : Float32) : Float32
      # If we have analysis patterns, use them to boost specific consonants
      if !@gemination_patterns.empty?
        # Look for patterns like "gg", "ll", "nn", etc.
        gemination_pattern = consonant + consonant
        pattern_frequency = @gemination_patterns[gemination_pattern]? || 0.0_f32
        
        # Combine base probability with pattern frequency
        # If pattern frequency is high, boost the probability
        enhanced_prob = base_prob + (pattern_frequency * 2.0_f32)  # Scale up pattern influence
        
        # Clamp to valid probability range
        [enhanced_prob, 1.0_f32].min
      else
        base_prob
      end
    end

    # Calculate vowel lengthening probability with custom base probability
    private def calculate_vowel_lengthening_probability_with_base(vowel : String, base_prob : Float32) : Float32
      # If we have analysis patterns, use them to boost specific vowels
      if !@vowel_lengthening_patterns.empty?
        # Look for patterns like "aa", "ee", "oo", etc.
        lengthening_pattern = vowel + vowel
        pattern_frequency = @vowel_lengthening_patterns[lengthening_pattern]? || 0.0_f32
        
        # Combine base probability with pattern frequency
        # If pattern frequency is high, boost the probability
        enhanced_prob = base_prob + (pattern_frequency * 2.0_f32)  # Scale up pattern influence
        
        # Clamp to valid probability range
        [enhanced_prob, 1.0_f32].min
      else
        base_prob
      end
    end

    # Selects a template the remaining complexity budget can pay for. When none
    # fits, the cheapest ones are used, so a word never leaves the language's patterns.
    private def select_template_for_budget(position : Symbol, budget : Float32?) : SyllableTemplate
      return @word_spec.select_template(position) unless budget

      weighted = @word_spec.syllable_templates.select(&.position_weights.has_key?(position))
      templates = weighted.empty? ? @word_spec.syllable_templates : weighted

      costs = templates.map { |t| {t, template_cost(t)} }
      limit = Math.max(budget, costs.min_of(&.last))
      affordable = costs.select { |_, cost| cost <= limit }.map(&.first)

      weights = affordable.map { |t| t.probability * (t.position_weights[position]? || 1.0_f32) }
      target = Random.rand * weights.sum
      affordable.each_with_index do |template, i|
        target -= weights[i]
        return template if target <= 0
      end
      affordable.last
    end

    # Complexity a template adds over a plain open syllable, which is free
    private def template_cost(template : SyllableTemplate) : Float32
      complexity_cost(template.pattern.chars.map { |symbol| symbol == 'V' || @phoneme_set.is_vowel_like_group?(symbol) })
    end

    # Complexity of a generated syllable, including any hiatus
    private def syllable_cost(syllable : Array(String)) : Float32
      vowels = syllable.map { |p| @phoneme_set.is_vowel?(p) }
      complexity_cost(vowels) + vowels.each_cons_pair.count { |a, b| a && b } * @hiatus_cost
    end

    # Costs of an onset cluster, a coda cluster and a single closing consonant.
    # `vowels` tells for each slot of the syllable whether it is a vowel.
    private def complexity_cost(vowels : Array(Bool)) : Float32
      return 0.0_f32 unless first_vowel = vowels.index(true)
      coda_size = vowels.size - 1 - vowels.rindex!(true)

      cost = 0.0_f32
      cost += @cluster_cost if first_vowel > 1
      cost += coda_size > 1 ? @complex_coda_cost : coda_size * SIMPLE_CODA_COST
      cost
    end

    # Checks if there's gemination or problematic vowel sequences across syllable boundaries
    private def has_syllable_boundary_gemination?(syllables : Array(Array(String))) : Bool
      return false if syllables.size < 2

      # Check each syllable boundary
      (0...syllables.size-1).each do |i|
        current_syllable = syllables[i]
        next_syllable = syllables[i+1]
        
        next if current_syllable.empty? || next_syllable.empty?
        
        # Check if last phoneme of current syllable equals first phoneme of next syllable
        if current_syllable.last == next_syllable.first
          return true
        end
        
        # Check for excessive vowel sequences across boundary
        if has_excessive_vowel_sequence?(current_syllable, next_syllable)
          return true
        end
      end

      false
    end

    # Checks if joining two syllables would create 3+ consecutive vowels
    private def has_excessive_vowel_sequence?(current_syllable : Array(String), next_syllable : Array(String)) : Bool
      # Look at the end of current syllable and start of next syllable
      # Check up to 2 phonemes from each syllable to catch sequences like "ua" + "o" = "uao"
      
      current_end = current_syllable.last(2)  # Last 1-2 phonemes
      next_start = next_syllable.first(2)     # First 1-2 phonemes
      
      # Combine them and check for 3+ consecutive vowels
      boundary_sequence = current_end + next_start
      
      vowel_count = 0
      max_consecutive_vowels = 0
      
      boundary_sequence.each do |phoneme|
        if @phoneme_set.is_vowel?(phoneme)
          vowel_count += 1
          max_consecutive_vowels = [max_consecutive_vowels, vowel_count].max
        else
          vowel_count = 0
        end
      end
      
      # Reject if we have 3+ consecutive vowels
      max_consecutive_vowels >= 3
    end

    # Checks if the entire word has 3+ consecutive vowels anywhere
    private def has_excessive_vowel_sequences?(phonemes : Array(String)) : Bool
      vowel_count = 0
      
      phonemes.each do |phoneme|
        if @phoneme_set.is_vowel?(phoneme)
          vowel_count += 1
          return true if vowel_count >= 3  # Found 3+ consecutive vowels
        else
          vowel_count = 0
        end
      end
      
      false
    end

    # Checks if the word has vowel gemination (identical adjacent vowels)
    private def has_vowel_gemination?(phonemes : Array(String)) : Bool
      return false if phonemes.size < 2
      
      (0...phonemes.size-1).each do |i|
        current = phonemes[i]
        next_phoneme = phonemes[i+1]
        
        # Check for identical adjacent vowels
        if @phoneme_set.is_vowel?(current) && current == next_phoneme
          return true
        end
      end
      
      false
    end

    private def matches_starting_type?(phonemes : Array(String)) : Bool
      matches_starting_type_override?(phonemes, @word_spec.starting_type)
    end

    private def matches_starting_type_override?(phonemes : Array(String), starting_type : Symbol?) : Bool
      return true unless starting_type

      first_phoneme = phonemes.first?
      return false unless first_phoneme

      case starting_type
      when :vowel then @phoneme_set.is_vowel?(first_phoneme)
      when :consonant then !@phoneme_set.is_vowel?(first_phoneme)
      else true
      end
    end

    private def init_sequential_state
      @sequential_state = {
        "current_combination" => 0,
        "current_count" => 0
      }
    end

    private def generate_sequential_word(combination_index : Int32) : String
      # For simplicity, generate combinations of single CV syllables
      consonants = @phoneme_set.get_consonants
      vowels = @phoneme_set.get_vowels
      
      return "" if consonants.empty? || vowels.empty?

      syllable_count = @word_spec.syllable_count.min
      
      # Calculate total combinations
      total_combinations = (consonants.size * vowels.size) ** syllable_count
      
      return "" if combination_index >= total_combinations

      # Convert combination index to phonemes
      phonemes = [] of String
      temp_index = combination_index
      
      syllable_count.times do
        vowel_index = temp_index % vowels.size
        temp_index //= vowels.size
        cons_index = temp_index % consonants.size
        temp_index //= consonants.size
        
        phonemes << consonants[cons_index]
        phonemes << vowels[vowel_index]
      end

      @romanizer.romanize(phonemes)
    end
  end
end