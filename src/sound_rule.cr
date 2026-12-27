require "./IPA/features"
require "./syllabifier"

module WordMage
  # A sound change such as "k becomes tʃ before front vowels". Made by `SoundRule::Reader`, and
  # applied by `SoundChanges`.
  class SoundRule
    # The rule can't be read. The message is for the user.
    class Invalid < Exception
    end

    enum Stress
      Any
      Stressed
      Unstressed
    end

    # One place in a pattern: a sound that fits, or an edge, which takes no place
    class Slot
      enum Kind
        Sound
        WordEdge
        SyllableEdge
      end

      getter kind : Kind
      # Any number of these, also none
      getter? repeated : Bool
      # For people, as "/k/" or "front vowel"
      getter label : String

      def initialize(@label : String, @kind : Kind = Kind::Sound, @repeated : Bool = false, &@test : String -> Bool)
        @known = {} of String => Bool
      end

      def self.edge(label : String, kind : Kind) : Slot
        new(label, kind) { false }
      end

      def fits?(sound : String) : Bool
        @known.fetch(sound) { @known[sound] = @test.call(sound) }
      end
    end

    # What takes the place of a target: these sounds, none if it is empty, or with `features`
    # the same sound with those changed
    record Result, sounds : Array(String), features : Array(String)? = nil

    getter changes : Array({Array(Slot), Result})
    # Any of these must come before and after the target. Empty if anything may.
    getter after : Array(Array(Slot))
    getter before : Array(Array(Slot))
    getter stress : Stress

    def initialize(@changes, @after = [] of Array(Slot), @before = [] of Array(Slot), @stress = Stress::Any)
    end

    # Reads the parts of a rule as people write them:
    #
    # - Sounds, as symbols of the language, as it spells them, or as other IPA
    # - `[front vowel]`: any sound with these features, see `IPA::Features`. `-` before one means without it
    # - `N`: any sound of the group with this code, unless it is a sound itself
    # - `#` for the edge of a word, and `.` for the edge of a syllable
    # - `C*`: any number of what comes before the star, also none
    # - A comma means "or"
    # - `∅`, `0` or nothing: no sound
    #
    # ## Example
    # ```crystal
    # reader = SoundRule::Reader.new({"k" => "k", "e" => "e"}, {"C" => ["k"]})
    # reader.read("k", "tʃ", before: "[front vowel]")
    # reader.read("p, t, k", "[voiced]", after: "V", before: "V")
    # reader.read("", "e", after: "#", before: "sC")   # adds a sound
    # ```
    class Reader
      NONE = {"", "∅", "0", "Ø"}

      # ## Parameters
      # - `sounds`: The sounds of the language, with their spelling
      # - `groups`: Sounds by the code of their group
      def initialize(sounds : Hash(String, String), @groups : Hash(String, Array(String)) = {} of String => Array(String))
        @readings = {} of String => String
        # A symbol of the language goes before a spelling, and that before other IPA
        sounds.each_key { |symbol| add_reading(symbol, symbol) }
        sounds.each { |symbol, spelling| add_reading(spelling, symbol) }
        IPA::BasicPhonemes.each { |phoneme| add_reading(phoneme.symbol, phoneme.symbol) }
        @longest = @readings.each_key.max_of(&.size).as(Int32)
        # Changed sounds are written as the language writes them, as "tʃ" for "t͡ʃ"
        @symbols = sounds.each_key.to_h { |symbol| {IPA::Features.key(symbol), symbol} }.as(Hash(String, String))
      end

      private def add_reading(text : String, sound : String) : Nil
        key = IPA::Features.key(text)
        @readings[key] ||= sound unless key.empty?
      end

      # Raises `Invalid` if the rule can't be read
      def read(target : String, result : String, before : String = "", after : String = "", stress : Stress = Stress::Any) : SoundRule
        targets = alternatives(target)
        results = alternatives(result)
        unless results.size == 1 || results.size == targets.size
          raise Invalid.new("There are #{targets.size} sounds to change, but #{results.size} to change them to. Give one for all, or one for each.")
        end
        before_slots, after_slots = context(before), context(after)
        changes = targets.map_with_index do |text, index|
          slots = slots_in(text)
          raise Invalid.new("Edges and * can only be used in what comes before or after.") if slots.any? { |slot| !slot.kind.sound? || slot.repeated? }
          {slots, result_in(results[results.size == 1 ? 0 : index], slots)}
        end
        adds = changes.any?(&.first.empty?)
        raise Invalid.new("Say what changes, or what to add.") if changes.all? { |(slots, new)| slots.empty? && new.sounds.empty? }
        raise Invalid.new("Say where to add the sound.") if adds && before_slots.empty? && after_slots.empty?
        SoundRule.new(changes, after_slots, before_slots, stress)
      end

      # The sound as the language writes it. Others are written without a tie bar.
      def symbol(sound : String) : String
        key = IPA::Features.key(sound)
        @symbols[key]? || key.unicode_normalize
      end

      private def alternatives(text : String) : Array(String)
        text.split(',').map(&.strip)
      end

      private def context(text : String) : Array(Array(Slot))
        return [] of Array(Slot) if text.strip.empty?
        alternatives(text).reject(&.empty?).map { |part| slots_in(part) }
      end

      private def result_in(text : String, slots : Array(Slot)) : Result
        return Result.new([] of String) if NONE.includes?(text)
        if text.starts_with?('[') && text.index(']') == text.size - 1
          raise Invalid.new("#{text} can only change one sound at a time.") unless slots.size == 1
          names = feature_names(text[1...-1])
          names.each do |name|
            feature, wanted = IPA::Features.read(name).not_nil!
            fixed = !wanted && !(IPA::Features::MARKS.has_key?(feature) || feature.in?("voiced", "rounded", "nasal"))
            raise Invalid.new("A sound can't be made “#{name}”.") if fixed || IPA::Features::KINDS.includes?(feature)
          end
          return Result.new([] of String, names)
        end
        sounds = tokens(text).map do |token|
          raise Invalid.new("“#{token}” can't be in what a sound becomes.") if token.starts_with?('[') || token.in?("#", ".", "*")
          symbol(@readings[IPA::Features.key(token)]? || other_sound(token))
        end
        Result.new(sounds)
      end

      private def slots_in(text : String) : Array(Slot)
        return [] of Slot if NONE.includes?(text)
        slots = [] of Slot
        tokens(text).each do |token|
          if token == "*"
            last = slots.pop?
            raise Invalid.new("* must follow a sound, a group or [features].") unless last && last.kind.sound? && !last.repeated?
            slots << Slot.new("any number of #{last.label}", repeated: true) { |sound| last.fits?(sound) }
          else
            slots << slot(token)
          end
        end
        slots
      end

      private def slot(token : String) : Slot
        case token
        when "#" then return Slot.edge("the edge of a word", Slot::Kind::WordEdge)
        when "." then return Slot.edge("the edge of a syllable", Slot::Kind::SyllableEdge)
        end
        if token.starts_with?('[')
          names = feature_names(token[1...-1])
          return Slot.new("a #{names.join(" ")} sound") { |sound| features = IPA::Features.new(sound); names.all? { |name| features.has?(name) } }
        end
        if sound = @readings[IPA::Features.key(token)]?
          key = IPA::Features.key(sound)
          return Slot.new("/#{sound}/") { |other| IPA::Features.key(other) == key }
        end
        if group = @groups[token]?
          keys = group.map { |member| IPA::Features.key(member) }.to_set
          return Slot.new("a sound of #{token}") { |other| keys.includes?(IPA::Features.key(other)) }
        end
        key = IPA::Features.key(other_sound(token))
        Slot.new("/#{token}/") { |other| IPA::Features.key(other) == key }
      end

      private def other_sound(token : String) : String
        raise Invalid.new("“#{token}” is no sound or group of this language, nor an IPA symbol.") unless IPA::Features.new(token).phoneme
        token.unicode_normalize
      end

      private def feature_names(text : String) : Array(String)
        names = text.downcase.split
        raise Invalid.new("There is nothing between the brackets.") if names.empty?
        names.each { |name| raise Invalid.new("“#{name}” isn't a feature.") unless IPA::Features.read(name) }
        names
      end

      # Splits a text into [features], signs, and sounds with their marks, longest first
      private def tokens(text : String) : Array(String)
        chars = IPA::Features.key(text).chars
        tokens = [] of String
        index = 0
        while index < chars.size
          char = chars[index]
          if char.whitespace?
            index += 1
            next
          end
          size = 1
          if char == '['
            size = chars[index..].index(']').try(&.+(1)) || raise Invalid.new("A [ has no ].")
          elsif !char.in?('#', '.', '*')
            size = Math.min(@longest, chars.size - index).downto(1).find { |length| @readings.has_key?(chars[index, length].join) } || 1
            while (mark = chars[index + size]?) && (mark.mark? || mark == 'ʼ' || IPA::LengthAndModifiers.includes?(mark))
              size += 1
            end
          end
          tokens << chars[index, size].join
          index += size
        end
        tokens
      end
    end
  end
end
