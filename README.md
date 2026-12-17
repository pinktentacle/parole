# parole

![the opening: a spoken wave, its syllables drop onto a staff and become the title](screenshots/opening.png)

Say a phrase into the microphone, then press K3. parole finds its rhythm
and its melody, and repeats it on the bar: after a few times the words
start to sing (the *speech-to-song* illusion). Then an instrument doubles
the voice, one note a syllable; then chords come under it, a bass; then a
rhythm that follows the words. The voice is played as it was said, never
retuned: the music is fitted to it, not the other way round. No
microphone, or nobody wants to start? A demo voice says a few phrases for
you.

## Install

- **norns-js**: open the scripts store (the bag button, top right), find it on the *made for
  norns-js* shelf, press **get**, then **restart** when the page asks.
- **norns**: in maiden, `;install https://github.com/pinktentacle/parole`,
  then SYSTEM > RESTART once so its engine is loaded.

In a browser, the page asks to use the microphone the first time:
parole needs it to hear you (or use the demo voice, E2).

## Play

| | |
|---|---|
| K3 | listening: take the last phrase; playing: the next layer |
| K2 | listening: back to the last phrase; playing: the layer before (from the voice alone: listening again) |
| K1 + K3 | a new phrase (stop, listen) |
| K1 + K2 | stop |
| K1 held | the details: tempo, key, tuning, sounds |

**Listening** — say something, a short sentence, then K3. The screen
shows what is heard: the level, mirrored, and the pitch as dots; the
phrase K3 would take is in brackets (the last one, between silences, six
seconds at most). If you are still talking when you press K3, parole
waits for the end.

On the screen, the wave is the voice as it is heard, the last six seconds,
mirrored about a line; the louder, the thicker. The small dots in it are the
pitch. The brackets, with K3 above them, hold the phrase K3 would take. The
round mark by the title grows with the level of the microphone.

![listening: the voice as it is heard, the last phrase in brackets, K3 takes it](screenshots/listening.png)

E2 chooses the source: the microphone, or one of six
demo phrases (K3 makes the demo voice say it, and it is taken by itself).
E1 mic gain, E3 the instrument.

With the demo voice the screen is the same. The title says which phrase it
is, here 2 of 6, the words are written under the wave, and the mark by the
title is a mouth that opens as it speaks. The demo voice is heard by the same
ear as the microphone.

![the demo voice: the phrase it says, heard by the same ear](screenshots/demo.png)

**Playing** — four layers, one after the other, each after a few
repetitions (*repetitions a stage*, at least eight seconds), always on a
bar line; the line along the top shows how far it is to the next one.
The four squares top left are the layers, *x5* how many times the voice
has been heard. The thin vertical line is where the loop is now, and the
dotted ones are the bars. The words at the bottom say what K3 does next.

**1. The voice** alone, on the bar. Its outline fades and the staff shows
through as it repeats. The outline is the voice as it was said; the dotted line is its pitch, and each
square on it is a syllable, at its pitch.

![the voice alone, looped: its outline, a dot a syllable at its pitch; the staff shows through as it repeats](screenshots/voice.png)

**2. + an instrument** (vibraphone, strings, piano, reed) plays its
melody: one note a syllable, the dots become notes on the staff. The five
lines are the staff.

![+ vibraphone: the syllables have settled on the staff as notes](screenshots/melody.png)

**3. + chords** and a bass, under the melody.

**4. + rhythm**: drums that follow the syllables. In the picture the chords
are the stacked bars under the staff, one bar a note, with the chord's name
under them and the one that plays brighter. The drums are the marks along the
bottom, brighter as they sound.

![+ rhythm: the chords as stacked bars, their names, the drums along the bottom](screenshots/rhythm.png)

E1 the balance voice / band, E2 the instrument, E3 the scale (from the
voice, major, minor, pentatonic, dorian). K1 + E1 the melody's octave,
K1 + E2 the chords' sound (pad, e-piano, harmonium), K1 + E3 the drums
(*with the words*, *backbeat*).

**The grid**: the bar being played, a column a sixteenth, each syllable
at its height in the scale (it lights as it is said, then as its note
plays). Rows 1-7 play the scale on the instrument: play along. Row 8: 1-4
the layers, 6 take a phrase (listening) or a new one (playing), 9-12 the
instruments, 13-15 the chords' sounds, 16 stop / start again. On a grid of
64, half a bar at a time on rows 1-6; row 7: 1-4 the instruments, 6-8 the
chords' sounds; row 8: 1-4 the layers, 6 a phrase, 8 stop / start again. On
a grid of 256 the melody has fifteen rows, two octaves, and the last row is
the same.

**Say it like you mean it.** A phrase of four to twelve syllables, said
naturally, with its ups and downs, works best: a question, an
exclamation, a name called. Leave a little silence before and after it.
A question that rises at its end (*are you coming?*; a *where* or
*what* question usually falls, like a statement): parole hears it, and
its chords lean towards ending on the dominant, still asking; a
statement's lean towards home.

## How it works

**Hearing.** The input (the microphone, or the demo voice) is written
into a ring of twelve seconds, in memory only. Every 10 ms the engine
measures the level between 300 and 2500 Hz (where the vowels are), the
hiss above 3 kHz (an *s*), the pitch and how sure the pitch tracker is;
it sends them ten at a time. The script keeps the last twelve seconds of
these and does all the listening in Lua. A quiet microphone (a phone's
has no gain control of its own) is heard as a loud one: the pitch
tracker hears it lifted until the room is just under its threshold, by
30 dB at most, and a phrase taken from it is brought to -8 dBFS at its
peak (by 40 dB at most, never lowered), near the demo voice's level.

**The phrase.** Activity is where the level stands above a gate (set from
the noise floor and the loudest moment heard); short gaps are filled,
short blips ignored. K3 takes the last stretch of activity with a voice
in it (a pitch: a door or a breath after it is passed over) that ends in
0.4 s of silence (cut at the quietest moment if longer than six
seconds), with a little before and after it, and the engine copies it
out of the ring.

**Syllables.** The syllable nuclei are the peaks of the level: at least
3 dB over the gate, 120 ms apart, with a dip of 2 dB between two of them,
and voiced (after de Jong and Wempe). A syllable starts where its level
rises to 6 dB under its peak: close to where it is *heard* to start (its
perceptual centre), which matters for the beat. Its pitch is the median
of the tracker over the nucleus, octave slips folded back to the phrase's
median; its weight comes from its level and its length.

**Tempo.** Every tempo from 70 to 140 BPM (in half steps, then refined)
is tried: the syllables are laid on a grid of sixteenths, and the tempo
whose grid they fall on best wins (their mean phase on the grid, how far
each is from it), with a preference for tempos near 100 and against two
syllables on the same step or a loop with too much silence. The loop is
a whole number of bars (up to four). Then the bar's one: the strongest
syllables go on strong beats; a phrase may start before the bar (a
pickup, up to half a bar).

**Melody.** The tuning follows the voice: its syllables' pitches sit
somewhere between the semitones, and the whole scale is shifted to meet
them (up to half a semitone), or A 440 if you prefer. The key is found
by matching the syllables' pitches, weighted by stress and length,
against the major and minor key profiles of Krumhansl and Kessler (a
little more for the key whose tonic is the last syllable). Each syllable
is snapped to the nearest note of the scale, after the contour is scaled
by *melody range*. The notes play *as said*, at the syllables' onsets
(each instrument a little ahead by its own attack), or *on the grid*.

**Chords.** One chord a bar (two when the loop is one bar), chosen among
the key's chords (sevenths or triads) by a search over the whole loop:
each chord scores for the melody notes it holds (more for long,
stressed, on-the-beat ones), for common progressions, and for how it
leads back to the start; the last chord leans to the tonic for a
statement, to the dominant for a question. Voicings move as little as
possible from chord to chord, under the melody.

**Rhythm.** *With the words*: a kick on the bar's one and on the
strongest syllables, a shaker on every syllable, a rim on the stressed
ones. *Backbeat*: kick on one and three, snare on two and four, hats
that lean on the syllables.

**The demo voice.** A formant synthesizer in the engine, after Klatt: a
glottal source through three vowel resonances, noise for the consonants,
breath. Its vowels are Peterson and Barney's averages. Each phrase is
written as syllables and sounds, given an intonation (a line that falls
through a statement, raised stressed syllables, a final fall or rise),
and sent to the engine sound by sound. It is heard by the same ear as the
microphone: what parole finds in it, it found by listening.

**Sounds.** Vibraphone: a struck bar (three modes, 1 : 3.98 : 10.0),
motor tremolo. Strings: bowed saws through a body resonance. Piano:
stiff-string partials, two strings slightly apart. Reed: a clarinet-like
odd-harmonic tone. Chords: a pad, an FM e-piano, a harmonium. A
finger bass; a small kit (kick, snare, rim, hat, shaker). The voice is
measured when it is taken (peak and RMS) and brought to a steady level;
the band dips a little under it; then shelves, a gentle compressor, a
reverb and a limiter.

**Research.** The illusion: D. Deutsch, T. Henthorn and R. Lapidis,
*Illusory transformation from speech to song*, JASA 129(4), 2011.
Syllable nuclei: N. de Jong and T. Wempe, *Praat script to detect
syllable nuclei and measure speech rate automatically*, Behavior Research
Methods 41(2), 2009. Perceptual centres: J. Morton, S. Marcus and C.
Frankish, *Perceptual centers (P-centers)*, Psychological Review 83(5),
1976. Keys: C. Krumhansl and E. Kessler, Psychological Review 89(4),
1982. The formant synthesizer: D. Klatt, *Software for a cascade/parallel
formant synthesizer*, JASA 67(3), 1980; vowels: G. Peterson and H.
Barney, JASA 24(2), 1952. And the music: Steve Reich's *Different Trains*
(1988), where the strings double recorded voices, and Hermeto Pascoal's
*som da aura*, speech harmonised.

## Measured

In norns-js, with the engine, the voice fed in as if from the
microphone: nine phrases from a computer voice (English and French, a
man's and a woman's). The syllables were counted right in six; in the
others, one or two were split or merged (two syllables said as one is
heard as one). The pitch is followed through the tracker's octave
errors; *are you coming to dinner?* is heard as a question, the
statements and *where did you put my keys?* as statements (the French
questions of that voice hardly rise, and are heard as statements).
The demo voice's six phrases: 6, 7, 9, 6, 4 and 7 syllables heard for
7, 7, 9, 6, 4 and 8 said; its two questions heard as questions. A
synthetic voice at -45 dBFS in a -65 dBFS room: 4 syllables (4 without
the lift), the phrase raised 28 dB; at -55 dBFS 4 (3 without), raised
38 dB; at -20 dBFS in a -45 dBFS room 4, as without; the room alone,
nothing heard. Level: RMS 0.07 for the voice alone, 0.10 to 0.12 with the
band, peaks under 0.85. The engine at 3 % CPU on average, 4.4 % at its
peak.

A computer voice is not a person in a room: **your voice is the real
test**.

## Parameters

- **parole**: listen to (the microphone, the demo voice), demo phrase,
  mic gain, stages (move on by themselves, by hand), repetitions a stage
- **the music**: instrument, melody octave, melody timing (as said, on
  the grid), melody range, scale, key (from the voice, or C to B),
  tuning (follow the voice, A 440), chords (pad, e-piano, harmonium),
  chord colour (sevenths, triads), bass, drums
- **mix**: voice <> band, voice, melody, chords, bass, drums, the band
  under the voice (ducking), reverb, reverb on the voice, reverb size,
  compression, bass, treble, demo voice in the room, level
- **phrases**: phrase 1-8, keep this phrase, load the phrase
- **midi**: out (channel 1 melody, 2 chords, 3 bass, 10 drums), out device

## Your voice

What the microphone hears stays in memory: a ring of twelve seconds,
written over all the time, and the phrase being played. Nothing is
written anywhere unless you ask: **keep this phrase** saves it to
`dust/data/parole/phrase1.wav` (to `phrase8`), with what parole found in
it (`phrase1.lua`); **load the phrase** plays it again. Delete those
files to forget them. Only the settings are saved on their own, in
`dust/data/parole/`.

## Licence

MIT.
