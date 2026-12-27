require "./syllabifier"

module WordMage
  # Where the stress of a word falls, counted from its start or its end.
  #
  # ## Example
  # ```crystal
  # stress = Stress.new(:second_to_last)
  # stress.syllable(3)                            # 1, the second of three
  # Stress.mark(sounds, syllables, [1])           # "kaˈlino"
  # ```
  struct Stress
    MARK = 'ˈ'

    enum Position
      First
      Last
      SecondToLast
      ThirdToLast
    end

    getter position : Position

    def initialize(@position : Position)
    end

    # The index of the stressed syllable in a word with this many. Words that are too short
    # have it on the first. Nil without syllables.
    def syllable(count : Int32) : Int32?
      return if count < 1
      index = case @position
              in .first?          then 0
              in .last?           then count - 1
              in .second_to_last? then count - 2
              in .third_to_last?  then count - 3
              end
      Math.max(index, 0)
    end

    # The sounds as text, with a mark before the syllables with these indexes
    def self.mark(sounds : Array(String), syllables : Array(Syllable), stressed : Enumerable(Int32)) : String
      starts = stressed.map { |index| syllables[index].start }.to_set
      String.build do |text|
        sounds.each_with_index do |sound, index|
          text << MARK if starts.includes?(index)
          text << sound
        end
      end
    end

    # Finds a syllable of a stem again in a form made from it: the index of the syllable that
    # has its vowel, or what took the vowel's place. When the stem fits in several places, as
    # with doubled syllables, the first counts. Nil when the form has little of the stem.
    def self.follow(stem : Array(String), syllable : Syllable, form : Array(String), form_syllables : Array(Syllable)) : Int32?
      return if form_syllables.empty?
      return unless places = align(stem, form)

      position = (0...stem.size).each do |distance|
        before = places[syllable.nucleus - distance]? if distance <= syllable.nucleus
        break before + distance if before
        after = places[syllable.nucleus + distance]?
        break after - distance if after
      end
      return unless position
      position = position.clamp(0, form.size - 1)
      form_syllables.index(&.includes?(position)) || form_syllables.rindex { |other| other.start <= position } || 0
    end

    # Where each sound of the stem is in the form, nil for those that aren't. Nil if fewer
    # than half are.
    private def self.align(stem : Array(String), form : Array(String)) : Array(Int32?)?
      if start = (0..form.size - stem.size).find { |index| form[index, stem.size] == stem }
        return Array(Int32?).new(stem.size) { |index| start + index }
      end

      # The longest sequence both have: common[i][j] is for stem[i..] and form[j..]
      common = Array.new(stem.size + 1) { Array.new(form.size + 1, 0) }
      (stem.size - 1).downto(0) do |i|
        (form.size - 1).downto(0) do |j|
          common[i][j] = stem[i] == form[j] ? common[i + 1][j + 1] + 1 : Math.max(common[i + 1][j], common[i][j + 1])
        end
      end
      return if common[0][0] * 2 < stem.size || common[0][0] == 0

      places = Array(Int32?).new(stem.size, nil)
      i = j = 0
      while i < stem.size && j < form.size
        if stem[i] == form[j]
          places[i] = j
          i += 1
          j += 1
        elsif common[i + 1][j] >= common[i][j + 1]
          i += 1
        else
          j += 1
        end
      end
      places
    end
  end
end
