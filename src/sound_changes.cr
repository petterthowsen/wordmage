require "./sound_rule"

module WordMage
  # Applies sound rules to words, in order. Each rule sees what the ones before it made, and is
  # applied to the whole word at once, so it never sees its own changes.
  class SoundChanges
    # Rules that add sounds stop having an effect in words longer than this
    MAX_SOUNDS = 1000

    # `base` is what syllables are split by: the sound before it changed, so that /tʃr/ from
    # /tr/ is still an onset
    private record Item, sound : String, base : String, stressed : Bool = false

    record Word, sounds : Array(String), syllables : Array(Syllable), stressed : Array(Int32)

    def initialize(@rules : Array(SoundRule), @syllabifier : Syllabifier, @reader : SoundRule::Reader)
    end

    # `stressed` holds the indexes of the stressed syllables. The block gets the index of each
    # rule that changes something.
    def apply(sounds : Array(String), syllables : Array(Syllable), stressed : Array(Int32), & : Int32 ->) : Word
      nuclei = stressed.map { |index| syllables[index].nucleus }
      items = sounds.map_with_index { |sound, index| Item.new(sound, sound, nuclei.includes?(index)) }
      @rules.each_with_index do |rule, index|
        next unless changed = change(items, rule)
        items = changed
        yield index
      end
      syllables = @syllabifier.split(items.map(&.base))
      Word.new(items.map(&.sound), syllables, stressed_in(items, syllables))
    end

    def apply(sounds : Array(String), syllables : Array(Syllable), stressed : Array(Int32)) : Word
      apply(sounds, syllables, stressed) { }
    end

    private def stressed_in(items : Array(Item), syllables : Array(Syllable)) : Array(Int32)
      items.each_index.select { |index| items[index].stressed }.compact_map { |index| syllables.index(&.includes?(index)) }.uniq.to_a
    end

    # Nil if the rule changes nothing
    private def change(items : Array(Item), rule : SoundRule) : Array(Item)?
      syllables = @syllabifier.split(items.map(&.base))
      stressed = stressed_in(items, syllables)
      starts = syllables.map(&.start).to_set
      place = Place.new(items.map(&.sound), starts)

      result = [] of Item
      changed = false
      moved = [] of Int32 # where in the result stressed sounds were lost
      index = 0
      while index <= items.size
        found = rule.changes.each do |(slots, new)|
          next unless place.at?(slots, index) && in_context?(place, rule, index, index + slots.size)
          next unless stress_fits?(rule.stress, syllables, stressed, index)
          replaced = items[index, slots.size]
          next unless replacement = replace(replaced, new)
          break {replaced, replacement}
        end
        if found
          replaced, replacement = found
          changed ||= replaced.map(&.sound) != replacement.map(&.sound)
          moved << result.size if replaced.any?(&.stressed) && replacement.none?(&.stressed)
          result.concat(replacement)
          index += replaced.size
          next unless replaced.empty?
        end
        items[index]?.try { |item| result << item }
        index += 1
      end
      return unless changed && result.size <= Math.max(MAX_SOUNDS, items.size)
      moved.each { |lost| stress_nearest(result, lost) }
      result
    end

    # Nil if the sound can't be changed that way
    private def replace(items : Array(Item), new : SoundRule::Result) : Array(Item)?
      sounds = new.sounds
      if features = new.features
        sounds = [@reader.symbol(IPA::Features.new(items.first.sound).with(features) || return)]
      end
      stressed = items.any?(&.stressed)
      replacement = sounds.map_with_index do |sound, index|
        old = items[index]? if items.size == sounds.size
        same_kind = old && vowel?(old.sound) == vowel?(sound)
        Item.new(sound, same_kind && old ? old.base : sound)
      end
      if stressed && (vowel = replacement.index { |item| vowel?(item.sound) })
        replacement[vowel] = replacement[vowel].copy_with(stressed: true)
      end
      replacement
    end

    private def vowel?(sound : String) : Bool
      IPA::Features.new(sound).has?("syllabic")
    end

    # Stress of a lost vowel goes to the nearest one left, before it if both are as near
    private def stress_nearest(items : Array(Item), lost : Int32) : Nil
      nearest = items.each_index.select { |index| vowel?(items[index].sound) && !crosses_word?(items, index, lost) }
        .min_by? { |index| {index < lost ? lost - 1 - index : index - lost, index < lost ? 0 : 1} }
      items[nearest] = items[nearest].copy_with(stressed: true) if nearest
    end

    private def crosses_word?(items : Array(Item), index : Int32, lost : Int32) : Bool
      (Math.min(index, lost)...Math.max(index, lost)).any? { |between| items[between].sound.blank? }
    end

    private def stress_fits?(stress : SoundRule::Stress, syllables, stressed, index : Int32) : Bool
      return true if stress.any?
      # Without any stress, no syllable counts as unstressed either
      return false if stressed.empty?
      return false unless syllable = syllables.index(&.includes?(index))
      stressed.includes?(syllable) == stress.stressed?
    end

    private def in_context?(place : Place, rule : SoundRule, start : Int32, finish : Int32) : Bool
      (rule.after.empty? || rule.after.any? { |slots| place.before?(slots, start) }) &&
        (rule.before.empty? || rule.before.any? { |slots| place.at?(slots, finish) })
    end

    # The sounds of a word, for finding patterns
    private struct Place
      def initialize(@sounds : Array(String), @syllable_starts : Set(Int32))
      end

      # Whether the slots fit from this index on
      def at?(slots : Array(SoundRule::Slot), index : Int32) : Bool
        borders = [index]
        slots.each { |slot| return false if (borders = past(slot, borders, 1)).empty? }
        true
      end

      # Whether the slots fit right before this index
      def before?(slots : Array(SoundRule::Slot), index : Int32) : Bool
        borders = [index]
        slots.reverse_each { |slot| return false if (borders = past(slot, borders, -1)).empty? }
        true
      end

      # The borders between sounds that can be reached by going past a slot from any of these.
      # Following all of them at once keeps patterns with several * fast.
      private def past(slot : SoundRule::Slot, borders : Array(Int32), step : Int32) : Array(Int32)
        case slot.kind
        in .word_edge?     then borders.select { |border| word_edge?(border, step) }
        in .syllable_edge? then borders.select { |border| word_edge?(border, step) || @syllable_starts.includes?(border) }
        in .sound?
          return borders.select { |border| fits?(slot, border, step) }.map(&.+(step)) unless slot.repeated?
          reached = borders.to_set
          borders.each do |border|
            while fits?(slot, border, step) && reached.add?(border + step)
              border += step
            end
          end
          reached.to_a
        end
      end

      private def fits?(slot : SoundRule::Slot, border : Int32, step : Int32) : Bool
        index = step > 0 ? border : border - 1
        0 <= index < @sounds.size && slot.fits?(@sounds[index])
      end

      # The end of a word when going right, its start when going left
      private def word_edge?(index : Int32, step : Int32) : Bool
        left, right = sound?(index - 1), sound?(index)
        step > 0 ? left && !right : right && !left
      end

      private def sound?(index : Int32) : Bool
        0 <= index < @sounds.size && !@sounds[index].blank?
      end
    end
  end
end
