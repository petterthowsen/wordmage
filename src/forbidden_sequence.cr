module WordMage
  # Sounds that must not follow each other in a word, also across syllables.
  #
  # Each slot is a list of sounds, any of which fits. The sequence can be tied to the start or
  # the end of the word.
  #
  # ## Example
  # ```crystal
  # ForbiddenSequence.new([["s"], ["r", "l"]])          # neither "sr" nor "sl"
  # ForbiddenSequence.new([["ŋ"]], at_start: true)      # no word starts with "ŋ"
  # ```
  struct ForbiddenSequence
    getter slots : Array(Array(String))
    getter? at_start : Bool
    getter? at_end : Bool

    def initialize(@slots : Array(Array(String)), @at_start : Bool = false, @at_end : Bool = false)
    end

    def in?(phonemes : Array(String)) : Bool
      last = phonemes.size - @slots.size
      return false if @slots.empty? || last < 0

      (0..last).any? do |index|
        next false if @at_start && index != 0
        next false if @at_end && index != last
        @slots.each_with_index.all? { |sounds, i| sounds.includes?(phonemes[index + i]) }
      end
    end
  end
end
