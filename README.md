# wordmage

WordMage is a Crystal library for generating words for constructed languages (conlangs). It provides a flexible, phoneme-based system for creating realistic-sounding words with customizable patterns, constraints, and generation modes.

## Installation

1. Add the dependency to your `shard.yml`:

   ```yaml
   dependencies:
     wordmage:
       github: petterthowsen/wordmage
   ```

2. Run `shards install`

## Usage

```crystal
require "wordmage"
puts "=== Words starting with vowels ==="
vowel_gen = WordMage::GeneratorBuilder.create
  .with_phonemes(["p", "t", "k", "r"], ["a", "e", "i", "o"])
  .with_syllable_patterns(["V", "CV", "CVC"])
  .with_syllable_count(WordMage::SyllableCountSpec.range(2, 3))
  .starting_with(:vowel)
  .build

5.times do
  puts vowel_gen.generate
end
```

### Custom groups and clusters

A pattern can use groups of your own beside `C` and `V`. Clusters can be written as they are spelled or in IPA.

```crystal
generator = WordMage::GeneratorBuilder.create
  .with_phonemes(["p", "t", "k", "m", "r"], ["a", "i"])
  .with_custom_group('R', ["r"])
  .with_syllable_templates([
    WordMage::SyllableTemplate.new("CV"),
    WordMage::SyllableTemplate.new("CRV", allowed_clusters: ["pr", "tr"]), # never "kr" or "mr"
  ])
  .with_syllable_count(WordMage::SyllableCountSpec.exact(2))
  .build
```

- Clusters that fit the groups, sound by sound, are the only ones used. If none fit, the pattern gives any combination of its groups.
- `CC` without custom groups takes any cluster in the list made of `C` sounds. With an empty list, or none that can be formed, it gives a single consonant. Without a list (`nil`), it combines consonants freely.
- `allowed_clusters` is about the start of a syllable, `allowed_coda_clusters` about the end.

### Doubled sounds

`with_gemination_probability` sets how often consonants double. A template can scale it with its own `gemination_probability`:

| Template | Chance of doubling, where possible |
|---|---|
| not set (`nil`) | the general probability |
| `0` | never |
| `0.3` | 30% of the general probability |

A general probability of 0 turns doubling off everywhere. Vowels work the same way, with `vowel_lengthening_probability`.

A sound with a length mark in its symbol, `ː` or `ˑ`, is never doubled, and neither is a short sound next to its own long form. With /a/ and /aː/, only /a/ is lengthened, and not in /aaː/.

With a complexity budget, a word gets only the doubled sounds that the syllables left enough budget for. They cost `with_gemination_cost` and `with_vowel_lengthening_cost`, and every further one in the word costs twice as much as the one before, or as `with_doubling_escalation` says.

### Vowel harmony between groups

```crystal
builder.with_vowel_harmony(WordMage::VowelHarmony.from_groups([["y", "ø"], ["u", "o"]], strength: 1.0_f32))
```

Vowels outside the groups, or in several, are neutral: they go with every group, and harmony looks past them. With a strength of 1, no word mixes the groups. A lower strength makes it less likely.

### Forbidden sequences

```crystal
builder.with_forbidden_sequences([
  WordMage::ForbiddenSequence.new([["s"], ["r", "l"]]),       # neither "sr" nor "sl", also across syllables
  WordMage::ForbiddenSequence.new([["ŋ"]], at_start: true),   # no word starts with "ŋ"
])
```

### Where a pattern is used

`position_weights` of a template can have `:initial`, `:medial`, `:final` and `:single`, for the syllable of a one-syllable word. Without `:single`, that syllable counts as `:initial`. A weight of 0 means never. If no template is left for a position, `GenerationError` is raised.

### Syllables and stress

```crystal
syllabifier = WordMage::Syllabifier.new(vowels, consonants, onsets: [[["t"], ["r"]]])  # "tr" can start a syllable
sounds = %w(k a p a t r a)
syllables = syllabifier.split(sounds)                                                  # ka.pa.tra
index = WordMage::Stress.new(:second_to_last).syllable(syllables.size)
WordMage::Stress.mark(sounds, syllables, [index].compact)                              # "kaˈpatra"
```

A single consonant goes with the next vowel, and of several, as many as an onset allows. Doubled consonants are always split. `Stress.follow` finds a syllable of a stem again in a form made from it, for stress that stays on the stem.

### Sound rules

```crystal
sounds = {"k" => "k", "t" => "t", "ʃ" => "sh", "a" => "a", "e" => "e"}              # with their spelling
reader = WordMage::SoundRule::Reader.new(sounds, {"V" => ["a", "e"], "C" => ["k", "t", "ʃ"]})
rules = [
  reader.read("k", "tʃ", before: "[front vowel]"),
  reader.read("[voiced obstruent]", "[voiceless]", before: "#"),
  reader.read("a", "ə", stress: :unstressed),
]
changes = WordMage::SoundChanges.new(rules, syllabifier, reader)
word = changes.apply(sounds_of_word, syllables, [stressed_index])                      # sounds, syllables, stressed
```

A place is a sound, a group code, or `[features]` (see `IPA::Features`), with `#` for a word edge, `.` for a syllable edge, `C*` for any number, and commas for "or". Rules apply in order, each to the whole word at once. `Reader#read` raises `SoundRule::Invalid` with a message for the user.

### Upgrading to 0.15.0

- Doubled sounds and repeated hiatus now count against the complexity budget. Before, their costs were ignored, so words with a budget have fewer of them. Without a budget, nothing changes.

### Upgrading to 0.11.0

- A template's `gemination_probability` or `vowel_lengthening_probability` of 0 used to mean "not set". It now means never. Leave it out, or pass `nil`, to use the general probability.
- Those two properties are now `Float32?`, and `SyllableTemplate#generate` no longer takes `retry_count`.
- Patterns with custom groups follow their cluster lists strictly. Before, other combinations slipped through.
- A repeated custom group, such as `FFV`, gives two sounds. Before, it usually gave one.

## Development
see [CLAUDE.md](CLAUDE.md)


## Contributing

1. Fork it (<https://github.com/petterthowsen/wordmage/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## Contributors

- [Petter Thowsen](https://github.com/petterthowsen) - creator and maintainer
