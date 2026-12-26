module WordMage
  # Maps phonemes to their written/romanized representations.
  #
  # RomanizationMap handles the conversion from internal phoneme representations
  # to their final written form. This allows using IPA or custom phoneme symbols
  # internally while outputting readable text.
  #
  # ## Example
  # ```crystal
  # romanizer = RomanizationMap.new({
  #   "p" => "p",
  #   "θ" => "th",    # IPA theta -> "th"
  #   "ʃ" => "sh",    # IPA esh -> "sh"
  #   "a" => "a"
  # })
  # word = romanizer.romanize(["p", "θ", "a"])  # "ptha"
  # ```
  class RomanizationMap
    property mappings : Hash(String, String)

    # Creates a new romanization map.
    #
    # ## Parameters
    # - `mappings`: Hash mapping phonemes to their written form (optional)
    def initialize(@mappings = Hash(String, String).new)
    end

    # Adds or updates a phoneme-to-romanization mapping.
    #
    # ## Parameters
    # - `phoneme`: The internal phoneme representation
    # - `romanization`: The written form to output
    def add_mapping(phoneme : String, romanization : String)
      @mappings[phoneme] = romanization
    end

    # Converts an array of phonemes to written text.
    #
    # ## Parameters
    # - `phonemes`: Array of phoneme strings to convert
    #
    # ## Returns
    # String with phonemes converted to their romanized form.
    # Unmapped phonemes are left as-is.
    #
    # ## Example
    # ```crystal
    # romanizer.romanize(["p", "θ", "a"])  # "ptha" (if θ -> "th")
    # ```
    def romanize(phonemes : Array(String)) : String
      phonemes.map { |p| @mappings[p]? || p }.join
    end

    # Reads texts, such as consonant clusters, as phonemes.
    #
    # Each text may be written in romanized form, in IPA or in a mix. It is read from left
    # to right, always taking the longest spelling or IPA symbol that matches. When several
    # sounds match the same text, a spelling wins over an IPA symbol, then a sound in
    # `preferred` over others, then the first one in the map. A character that matches
    # nothing is kept as it is.
    #
    # ## Parameters
    # - `texts`: The texts to read
    # - `preferred`: The sounds expected in the texts. They don't need a mapping
    #
    # ## Example
    # ```crystal
    # romanizer = RomanizationMap.new({"t" => "t", "θ" => "th", "d͡ʒ" => "j", "j" => "y"})
    # romanizer.read_all(["thr", "θr", "tj"], ["r"]) # [["θ", "r"], ["θ", "r"], ["t", "d͡ʒ"]]
    # ```
    def read_all(texts : Array(String), preferred : Enumerable(String) = [] of String) : Array(Array(String))
      sounds = @mappings.keys.partition { |sound| preferred.includes?(sound) }.flat_map(&.itself)
      sounds.concat(preferred).uniq!

      readings = {} of String => String
      sounds.each { |sound| @mappings[sound]?.try { |spelling| readings[normalize(spelling)] ||= sound } }
      sounds.each { |sound| readings[normalize(sound)] ||= sound }
      readings.delete("")
      longest = readings.each_key.max_of?(&.size) || 1

      texts.map { |text| read(normalize(text), readings, longest) }
    end

    private def read(text : String, readings : Hash(String, String), longest : Int32) : Array(String)
      phonemes = [] of String
      index = 0
      while index < text.size
        size = Math.min(longest, text.size - index).downto(1).find { |n| readings.has_key?(text[index, n]) } || 1
        part = text[index, size]
        phonemes << (readings[part]? || part)
        index += size
      end
      phonemes
    end

    # "ç" can be one character or two, which look the same
    private def normalize(text : String) : String
      text.ascii_only? ? text : text.unicode_normalize
    end
  end
end
