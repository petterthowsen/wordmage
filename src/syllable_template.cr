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
    property pattern : String
    property constraints : Array(String)
    property hiatus_probability : Float32
    property gemination_probability : Float32
    property vowel_lengthening_probability : Float32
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
    # - `gemination_probability`: Chance (0.0-1.0) for consonant doubling in this template
    # - `vowel_lengthening_probability`: Chance (0.0-1.0) for vowel doubling in this template
    # - `position_weights`: Weights for using this template at different positions
    # - `allowed_clusters`: Specific onset clusters allowed for CC patterns (optional, in romanized form)
    # - `allowed_coda_clusters`: Specific coda clusters allowed for CC at end (optional, in romanized form)
    # - `probability`: Relative weight for selecting this template (default 1.0)
    def initialize(@pattern : String, @constraints : Array(String) = [] of String, @hiatus_probability : Float32 = 0.0_f32, @gemination_probability : Float32 = 0.0_f32, @vowel_lengthening_probability : Float32 = 0.0_f32, @position_weights : Hash(Symbol, Float32) = Hash(Symbol, Float32).new, @allowed_clusters : Array(String)? = nil, @allowed_coda_clusters : Array(String)? = nil, @probability : Float32 = 1.0_f32)
    end

    # Generates a syllable using this template.
    #
    # ## Parameters
    # - `phonemes`: PhonemeSet to sample from
    # - `position`: Syllable position (`:initial`, `:medial`, `:final`)
    # - `romanizer`: Optional romanization map for parsing romanized clusters
    # - `retry_count`: Internal parameter to limit recursion depth
    #
    # ## Returns
    # Array of phoneme strings forming the syllable
    #
    # ## Note
    # Automatically retries if constraints are violated, up to a maximum retry limit
    def generate(phonemes : PhonemeSet, position : Symbol, romanizer : RomanizationMap? = nil, retry_count : Int32 = 0) : Array(String)
      # Prevent infinite recursion by limiting retry attempts
      max_retries = 10
      if retry_count >= max_retries
        # Fall back to a simplified pattern after too many retries
        return generate_fallback(phonemes, position)
      end
      # Check if pattern has multiple consonants that would be adjacent
      if has_adjacent_consonants?
        # Multiple consonants patterns require explicit cluster definitions
        if @pattern.starts_with?("CC") || @pattern.ends_with?("CC")
          return generate_with_clusters(phonemes, position, romanizer)
        else
          # Fallback to basic vowel detection using the IPA module
          return generate_fallback(phonemes, position)
        end
      end

      # Regular generation for simple patterns (C and V are never adjacent)
      syllable = [] of String

      begin
        @pattern.each_char { |symbol| append_symbol(syllable, symbol, phonemes, position) }
      rescue ex : Exception
        # If pattern symbol is unknown, re-raise immediately (don't retry)
        if ex.message && ex.message.not_nil!.includes?("Unknown pattern symbol")
          raise ex
        end
        # For other exceptions, fall through to retry logic
      end

      # Retry if constraints violated or has illegal sequences
      if validate(syllable) && !has_illegal_adjacent_consonants?(syllable, phonemes)
        syllable
      else
        generate(phonemes, position, romanizer, retry_count + 1)
      end
    end

    # Generates a syllable whose pattern starts and/or ends with a consonant cluster.
    # A cluster with no usable definition is reduced to a single consonant.
    private def generate_with_clusters(phonemes : PhonemeSet, position : Symbol, romanizer : RomanizationMap? = nil, retry_count : Int32 = 0) : Array(String)
      onset_size = @pattern.starts_with?("CC") ? @pattern.each_char.take_while(&.==('C')).size : 0
      body = @pattern[onset_size..]
      coda_size = body.ends_with?("CC") ? body.reverse.each_char.take_while(&.==('C')).size : 0
      body = body[0, body.size - coda_size]

      return generate_fallback(phonemes, position) if retry_count >= 10 || body.includes?("CC")

      syllable = [] of String
      syllable.concat(pick_cluster(@allowed_clusters, onset_size, phonemes, position, romanizer)) if onset_size > 0
      body.each_char { |symbol| append_symbol(syllable, symbol, phonemes, position) }
      syllable.concat(pick_cluster(@allowed_coda_clusters, coda_size, phonemes, position, romanizer)) if coda_size > 0

      if validate(syllable)
        syllable
      else
        generate_with_clusters(phonemes, position, romanizer, retry_count + 1)
      end
    end

    # Picks an allowed cluster the phoneme set can form, by the weights of its phonemes.
    # Without a list of allowed clusters, combines different consonants freely.
    private def pick_cluster(allowed : Array(String)?, size : Int32, phonemes : PhonemeSet, position : Symbol, romanizer : RomanizationMap?) : Array(String)
      consonants = phonemes.get_consonants(position)

      if allowed
        clusters = allowed.map { |cluster| parse_romanized_cluster(cluster, romanizer) }
        clusters.select!(&.all? { |phoneme| consonants.includes?(phoneme) })
        cluster = weighted_cluster(clusters, phonemes.symbol_weights)
        return cluster if cluster
      elsif consonants.size >= size
        return Array.new(size) do
          phonemes.weighted_sample(consonants).tap { |picked| consonants = consonants.reject(picked) }
        end
      end

      [phonemes.sample_phoneme(:consonant, position)]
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

    # Adds the phoneme for one pattern symbol, or two when a vowel gets a hiatus
    private def append_symbol(syllable : Array(String), symbol : Char, phonemes : PhonemeSet, position : Symbol) : Nil
      case symbol
      when 'C'
        syllable << phonemes.sample_phoneme(:consonant, position)
      when 'V'
        vowel = phonemes.sample_phoneme(:vowel, position)
        syllable << vowel
        syllable << generate_different_vowel(phonemes, vowel, position) if hiatus?
      else
        raise "Unknown pattern symbol '#{symbol}'" unless phonemes.has_custom_group?(symbol)

        phoneme = phonemes.sample_phoneme(symbol, position)
        syllable << phoneme
        if phonemes.is_vowel_like_group?(symbol) && hiatus?
          syllable << generate_different_custom_phoneme(phonemes, symbol, phoneme, position)
        end
      end
    end

    private def hiatus? : Bool
      allows_hiatus? && Random.rand < @hiatus_probability
    end

    # Fallback to simpler pattern when clusters don't work
    private def generate_fallback(phonemes : PhonemeSet, position : Symbol) : Array(String)
      # Simplify pattern by removing consecutive identical symbols
      # CCV -> CV, CCCV -> CV, FFF -> F, etc.
      simplified_pattern = simplify_pattern(@pattern)
      
      syllable = [] of String
      simplified_pattern.each_char do |symbol|
        case symbol
        when 'C'
          syllable << phonemes.sample_phoneme(:consonant, position)
        when 'V'
          syllable << phonemes.sample_phoneme(:vowel, position)
        else
          # Handle custom symbols
          if phonemes.has_custom_group?(symbol)
            syllable << phonemes.sample_phoneme(symbol, position)
          else
            raise "Unknown pattern symbol '#{symbol}'"
          end
        end
      end
      
      syllable
    end

    # Simplifies a pattern by removing consecutive identical symbols
    # Examples: "CCV" -> "CV", "FFVC" -> "FVC", "CCCVCC" -> "CVC"
    private def simplify_pattern(pattern : String) : String
      return pattern if pattern.empty?
      
      result = String.build do |str|
        prev_char = nil
        pattern.each_char do |char|
          if char != prev_char
            str << char
            prev_char = char
          end
        end
      end
      
      result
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

    # Generates a vowel different from the given vowel for hiatus.
    #
    # ## Parameters
    # - `phonemes`: PhonemeSet to sample from
    # - `exclude_vowel`: The vowel to avoid (to prevent gemination)
    # - `position`: Syllable position
    #
    # ## Returns
    # A different vowel, or the same vowel if no alternatives exist
    private def generate_different_vowel(phonemes : PhonemeSet, exclude_vowel : String, position : Symbol) : String
      available_vowels = phonemes.get_vowels(position).reject { |v| v == exclude_vowel }
      
      if available_vowels.empty?
        # Fallback to any vowel if no alternatives (rare case)
        phonemes.sample_phoneme(:vowel, position)
      else
        # Use weighted sampling if weights exist
        if phonemes.symbol_weights.empty?
          available_vowels.sample
        else
          weighted_sample_vowels(available_vowels, phonemes)
        end
      end
    end

    # Generates a phoneme different from the given phoneme for hiatus in custom groups.
    #
    # ## Parameters
    # - `phonemes`: PhonemeSet to sample from
    # - `symbol`: Custom group symbol
    # - `exclude_phoneme`: The phoneme to avoid (to prevent gemination)
    # - `position`: Syllable position
    #
    # ## Returns
    # A different phoneme from the custom group, or the same phoneme if no alternatives exist
    private def generate_different_custom_phoneme(phonemes : PhonemeSet, symbol : Char, exclude_phoneme : String, position : Symbol) : String
      available_phonemes = phonemes.get_custom_group(symbol, position).reject { |p| p == exclude_phoneme }
      
      if available_phonemes.empty?
        # Fallback to any phoneme from the group if no alternatives (rare case)
        phonemes.sample_phoneme(symbol, position)
      else
        # Use weighted sampling if weights exist
        if phonemes.weights.empty?
          available_phonemes.sample
        else
          weighted_sample_custom(available_phonemes, phonemes)
        end
      end
    end

    # Weighted sampling for vowels excluding specific vowel
    private def weighted_sample_vowels(candidates : Array(String), phonemes : PhonemeSet) : String
      symbol_weights = phonemes.symbol_weights
      weighted_candidates = candidates.select { |c| symbol_weights.has_key?(c) }
      
      if weighted_candidates.empty?
        return candidates.sample
      end

      total_weight = weighted_candidates.sum { |c| symbol_weights[c] }
      return candidates.sample if total_weight <= 0
      target = Random.rand * total_weight
      current_weight = 0.0_f32

      weighted_candidates.each do |candidate|
        current_weight += symbol_weights[candidate]
        return candidate if current_weight >= target
      end

      weighted_candidates.first
    end

    # Weighted sampling for custom group phonemes excluding specific phoneme
    private def weighted_sample_custom(candidates : Array(String), phonemes : PhonemeSet) : String
      weighted_candidates = candidates.select { |c| phonemes.weights.has_key?(c) }
      
      if weighted_candidates.empty?
        return candidates.sample
      end

      total_weight = weighted_candidates.sum { |c| phonemes.weights[c] }
      target = Random.rand * total_weight
      current_weight = 0.0_f32

      weighted_candidates.each do |candidate|
        current_weight += phonemes.weights[candidate]
        return candidate if current_weight >= target
      end

      weighted_candidates.first
    end

    # Checks if this pattern would create adjacent consonants
    private def has_adjacent_consonants? : Bool
      # Look for CC sequences in the pattern
      @pattern.includes?("CC") || 
      # Or patterns like CVCVC where middle Cs could be problematic
      (@pattern.count('C') > 1 && has_potential_consonant_adjacency?)
    end

    # Checks if pattern could create consonant adjacency issues
    private def has_potential_consonant_adjacency? : Bool
      # For patterns like CVC, consonants are separated by vowels so no adjacency
      # For patterns like CCVC, CVCC, or longer patterns, check for adjacent Cs
      prev_was_c = false
      @pattern.each_char do |char|
        if char == 'C'
          return true if prev_was_c  # Found CC
          prev_was_c = true
        else
          prev_was_c = false
        end
      end
      false
    end

    # Checks if syllable has illegal adjacent consonants (not in defined clusters)
    private def has_illegal_adjacent_consonants?(syllable : Array(String), phoneme_set : PhonemeSet? = nil) : Bool
      return false if syllable.size < 2
      
      # Find all adjacent consonant pairs
      (0...syllable.size-1).each do |i|
        current = syllable[i]
        next_phoneme = syllable[i+1]
        
        # Skip if not both consonants
        next if is_vowel?(current, phoneme_set) || is_vowel?(next_phoneme, phoneme_set)
        
        # We have adjacent consonants - check if they're in allowed clusters
        cluster = current + next_phoneme
        
        # Determine if this is onset or coda position
        is_onset = i == 0
        is_coda = i+1 == syllable.size-1
        
        if is_onset && @allowed_clusters
          return true unless @allowed_clusters.not_nil!.includes?(cluster)
        elsif is_coda && @allowed_coda_clusters
          return true unless @allowed_coda_clusters.not_nil!.includes?(cluster)
        else
          # Adjacent consonants not in defined positions - illegal
          return true
        end
      end
      
      false
    end

    # Helper method to check if phoneme is vowel
    # Delegates to PhonemeSet for accurate vowel detection including custom groups
    private def is_vowel?(phoneme : String, phoneme_set : PhonemeSet? = nil) : Bool
      # If phoneme_set is provided, use its knowledge of vowels
      return phoneme_set.is_vowel?(phoneme) if phoneme_set

      IPA::Utils.is_vowel? phoneme
    end

    # Parses a romanized cluster into individual phoneme symbols
    # For example: "thr" becomes ["θ", "r"] using the romanization map
    private def parse_romanized_cluster(cluster : String, romanizer : RomanizationMap?) : Array(String)
      return cluster.chars.map(&.to_s) unless romanizer
      
      # Parse the cluster by finding the longest matching romanized sequences
      phonemes = [] of String
      i = 0
      
      while i < cluster.size
        # Try to find the longest matching romanized form starting at position i
        found = false
        
        # Check from longest possible substring down to single character
        max_length = [cluster.size - i, 3].min  # Max reasonable romanization length is 3 (like "thr")
        max_length.downto(1) do |length|
          substring = cluster[i, length]
          
          # Find IPA phoneme that maps to this romanized form
          romanizer.mappings.each do |ipa_phoneme, romanized_form|
            if romanized_form == substring
              phonemes << ipa_phoneme
              i += length
              found = true
              break
            end
          end
          
          break if found
        end
        
        # If no mapping found, treat as literal character
        unless found
          phonemes << cluster[i].to_s
          i += 1
        end
      end
      
      phonemes
    end
  end
end