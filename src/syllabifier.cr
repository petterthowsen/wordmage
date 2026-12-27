require "./IPA/ipa"

module WordMage
  # A syllable, as a stretch of the sounds of a word. `nucleus` is the index of its vowel.
  record Syllable, start : Int32, nucleus : Int32, size : Int32 do
    def includes?(index : Int32) : Bool
      start <= index < start + size
    end
  end

  # Splits words into syllables.
  #
  # - Every vowel is the core of a syllable. The same vowel twice is one long vowel, and a
  #   consonant with a syllabic mark, such as n̩, counts as a vowel.
  # - A single consonant between vowels starts the next syllable.
  # - Of several, as many start the next syllable as an onset allows. A doubled consonant is
  #   always split.
  # - A sound without letters, such as a hyphen or a space, ends a syllable and is in none.
  #
  # ## Example
  # ```crystal
  # syllabifier = Syllabifier.new(["a", "i"], ["p", "t", "r"], [[["t"], ["r"]]])
  # syllabifier.split(%w(p a t r a)).size # 2, "pa" and "tra"
  # ```
  class Syllabifier
    SYLLABIC_MARKS = {'\u0329', '\u030D'}

    # ## Parameters
    # - `vowels`, `consonants`: The sounds of the language. Others are judged by their usual value
    # - `onsets`: Groups of consonants a syllable can start with. Each has a slot for every
    #   sound, with the sounds that fit it, as in `ForbiddenSequence`
    def initialize(vowels : Enumerable(String), consonants : Enumerable(String) = [] of String, onsets : Array(Array(Array(String))) = [] of Array(Array(String)))
      @vowels = vowels.to_set
      @consonants = consonants.to_set
      @onsets = onsets.group_by(&.size).as(Hash(Int32, Array(Array(Array(String)))))
    end

    # The syllables in order. Empty for a word without vowels.
    def split(sounds : Array(String)) : Array(Syllable)
      syllables = [] of Syllable
      start = 0
      while start < sounds.size
        if separator?(sounds[start])
          start += 1
          next
        end
        finish = (start...sounds.size).find { |index| separator?(sounds[index]) } || sounds.size
        add_syllables(sounds, start, finish, syllables)
        start = finish
      end
      syllables
    end

    private def add_syllables(sounds, start : Int32, finish : Int32, syllables : Array(Syllable)) : Nil
      nuclei = nuclei_in(sounds, start, finish)
      nuclei.each_with_index do |(nucleus, nucleus_end), index|
        following = nuclei[index + 1]?.try(&.first)
        syllable_end = following ? following - onset_size(sounds, nucleus_end, following) : finish
        syllables << Syllable.new(start, nucleus, syllable_end - start)
        start = syllable_end
      end
    end

    # Each vowel, long ones as one: {first index, index after it}
    private def nuclei_in(sounds, start : Int32, finish : Int32) : Array({Int32, Int32})
      nuclei = [] of {Int32, Int32}
      index = start
      while index < finish
        first = index
        index += 1
        next unless vowel?(sounds[first])
        while index < finish && (modifier?(sounds[index]) || sounds[index] == sounds[first])
          index += 1
        end
        nuclei << {first, index}
      end
      nuclei
    end

    # How many of the consonants between two vowels belong to the second one
    private def onset_size(sounds, start : Int32, finish : Int32) : Int32
      count = finish - start
      single = Math.min(1, count)
      # A mark that stands alone goes with the consonant before it
      while single < count && modifier?(sounds[finish - single])
        single += 1
      end
      count.downto(single + 1).find { |size| onset?(sounds, finish - size, size) } || single
    end

    private def onset?(sounds, start : Int32, size : Int32) : Bool
      return false unless onsets = @onsets[size]?
      return false if (start + 1...start + size).any? { |index| sounds[index] == sounds[index - 1] }
      onsets.any? { |slots| slots.each_with_index.all? { |slot, offset| slot.includes?(sounds[start + offset]) } }
    end

    private def vowel?(sound : String) : Bool
      return true if @vowels.includes?(sound) || sound.each_char.any?(&.in?(SYLLABIC_MARKS))
      !@consonants.includes?(sound) && !modifier?(sound) && IPA::Utils.is_vowel?(sound)
    end

    private def modifier?(sound : String) : Bool
      sound.each_char.all? { |char| char.mark? || IPA::LengthAndModifiers.includes?(char) }
    end

    private def separator?(sound : String) : Bool
      return false if @vowels.includes?(sound) || @consonants.includes?(sound)
      sound.each_char.none? { |char| char.letter? || char.mark? || IPA::LengthAndModifiers.includes?(char) }
    end
  end
end
