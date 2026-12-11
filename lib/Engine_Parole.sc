// Engine_Parole -- say a phrase: it is repeated until it sings, then an
// instrument doubles its melody, chords and a rhythm come under it.
//
// THE EAR. The microphone (or the demo voice) is written all the time
// into a ring of twelve seconds, in memory only. Every 10 ms the ear
// takes four measures: the level of the voice band (300-2500 Hz, where
// the vowels are: a syllable's nucleus is a peak of it), the level of the
// hiss above 3 kHz (the "s" that may start a phrase), the pitch (Pitch.kr,
// 65-500 Hz) and whether there is one. Ten of these frames go to the
// script ten times a second, with the server's time and where the ring
// was being written then. The script finds the last phrase in them, its
// syllables, their pitches, and asks for the phrase to be copied out of
// the ring into one of two phrase buffers (take). Nothing is written to
// disk unless the script asks (keep). The pitch tracker hears the
// microphone lifted until the room is just under its threshold (see the
// ear): a phone's microphone has no gain control of its own.
//
// THE PHRASE. A phrase taken from the microphone is brought, in its
// buffer, to -8 dBFS at its peak (by 40 dB at most, never down): near the
// demo voice's level (its tanh stops at -6 dBFS). The script's own level
// measure (meas) then reads the raised phrase.
//
// THE VOICE is played from its buffer as it was said: never retuned,
// never stretched (PlayBuf at the buffer's own rate).
//
// THE INSTRUMENTS. A vibraphone (an aluminium bar's three tuned modes,
// 1 : 4 : 10, struck by a soft mallet whose contact time sets the
// brightness, the motor's tremolo, the damper), a bowed string (a
// sawtooth, the Helmholtz motion, with the bow's noise and a body's
// resonances, vibrato coming in late), a piano (ten stiff partials, a
// hammer, two strings a little apart) and a reed (a clarinet: odd
// harmonics that brighten with the breath). Chords on a pad, an electric
// piano or a harmonium; a finger bass; a small kit (kick, snare,
// cross-stick, hi-hat, shaker).
//
// THE DEMO VOICE: a formant synthesizer (Klatt's cascade of resonators:
// a buzz through four formants, noise for the consonants). The script
// sends its targets as it speaks (say).
//
//   take(slot, pos, dur)      copy dur s of the ring from pos (s, ring
//                             time) into phrase buffer slot (0, 1)
//                             (/parole/took when it is there, raised if it
//                             came from the microphone)
//   meas(slot, dur)           how loud it is (/parole/level)
//   voice(slot, start, dur, gain)    play the phrase from start (s)
//   note(inst, freq, vel, dur)       0 vibraphone 1 strings 2 piano 3 reed
//   chord(kind, f1, f2, f3, f4, vel, dur)   0 pad 1 e-piano 2 harmonium
//                             (f4 0: a triad)
//   bass(freq, vel, dur)      one at a time
//   drum(v, vel)              0 kick 1 snare 2 cross-stick 3 hat 4 shaker
//   speaker(on, hear)         the demo voice (hear: how loud in the room)
//   say(f0, f1, f2, f3, av, ah, an, nf, nrq, flag)   its targets: pitch,
//                             formants, voicing, aspiration, frication and
//                             where (nf, nrq), the formants' glide time
//   amp(group, x), send(group, x)    0 voice 1 melody 2 chords 3 bass 4 drums
//   mix(voice, band)          the two halves of the mix
//   hush                      everything sounding fades out
//   mic(on), micgain(x)
//   keep(slot, path, dur), recall(slot, path)   a phrase to and from a file
//   fx(name, x)               comp, bass, treble (dB), room, damp, duck
//   space(x), level(x)
//
//   to the script (OSC, port 10111):
//   /parole/f t ring_pos [band hiss pitch has] x 10   (oldest frame first)
//   /parole/took slot seconds raise   (seconds -1: recalled from a file;
//                             raise: the gain a take from the microphone
//                             was brought up by, 1 otherwise)
//   /parole/level slot peak rms

Engine_Parole : CroneEngine {
	classvar <ringSecs = 12, <phraseSecs = 7;
	// the peak a phrase from the microphone is brought to, and by how much
	// at most
	classvar <takeLevel = 0.4, <maxLift = 100;
	var ring, phr, ringFrames, phraseFrames, sr, demoBus, vBus, bBus, vSend, bSend,
		grpS, grpN, ear, master, speaker, bassNode, bassUntil = 0, lua, osc, amps, sends, micOn = false;

	*new { arg context, doneCallback;
		^super.new(context, doneCallback);
	}

	*defs {
		// every sound: its group's level, a quick fade on hush, the dry bus
		// and the reverb's
		var out = { arg sig;
			sig = sig * \amp.ir(1) * \fade.kr(1).lag(0.05);
			Out.ar(\out.ir(0), sig);
			Out.ar(\fx.ir(0), sig * \send.ir(0));
		};
		// the membrane's modes, relative to (0,1)
		var bessel = [1.0, 1.594, 2.136, 2.296, 2.653, 2.918, 3.156, 3.501];
		// a strike: a raised-cosine pulse of tw seconds, of unit area (in
		// samples): the longer the contact, the fewer the highs
		var strike = { arg tw;
			EnvGen.ar(Env([0, 1, 0], [tw * 0.5, tw * 0.5], \sin)) * (2 / (tw * SampleRate.ir))
		};
		^[
			// ------------------------------------------------------------ the ear
			SynthDef(\parole_ear, {
				var mic = SoundIn.ar(0) * \micgain.kr(1).lag(0.1) * \mic.kr(0).lag(0.05);
				var demo = In.ar(\demo.ir(0));
				var in = mic + demo;
				var rb = \ring.ir(0);
				var ph = Phasor.ar(0, 1, 0, BufFrames.ir(rb));
				var band = LPF.ar(LPF.ar(HPF.ar(HPF.ar(in, 300), 300), 2500), 2500);
				var hiss = HPF.ar(HPF.ar(in, 3000), 3000);
				// the power, smoothed (two 30 Hz poles), as an amplitude
				var e = A2K.kr(LPF.ar(LPF.ar(band.squared, 30), 30).max(0).sqrt);
				var h = A2K.kr(LPF.ar(LPF.ar(hiss.squared, 30), 30).max(0).sqrt);
				// THE PITCH OF A QUIET MICROPHONE. The tracker looks for a pitch
				// only where the sound passes its threshold (0.002, -54 dBFS),
				// set for the demo voice; a phone's microphone, with no gain
				// control of its own, hears a voice under it. So the tracker
				// hears the microphone lifted until the room is 6 dB under that
				// threshold (by 30 dB at most, never down): silent in the room,
				// it follows a voice that stands out of it, as it did with a
				// loud microphone. The room is the low of the level, followed
				// in dB: it falls 30 dB a second but rises only 4, so a phrase
				// does not carry it far. Only the tracker hears the lift: the
				// ring and the levels are as heard, and the demo voice is not
				// lifted.
				var low = LPF.ar(mic, 1000);
				var room = Slew.kr(A2K.kr(Amplitude.ar(low, 0.002, 0.08)).max((-90).dbamp).ampdb, 4, 30);
				var lift = (-60 - room).dbamp.clip(1, 31.6);
				var pitch = Pitch.kr((low * lift) + LPF.ar(demo, 1000), 150, 65, 500, 100, 16, 3, 0.002, 0.5, 2);
				var now = Sweep.kr(0, 1);
				var tick = Impulse.kr(10);
				var frames = Array.fill(10, { arg k;
					var dl = (9 - k) * 0.01;
					[DelayN.kr(e, 0.1, dl), DelayN.kr(h, 0.1, dl), DelayN.kr(pitch[0], 0.1, dl), DelayN.kr(pitch[1], 0.1, dl)]
				}).flat;
				BufWr.ar(in, rb, ph);
				SendReply.kr(tick, '/parole/f', [now, A2K.kr(ph) / SampleRate.ir] ++ frames);
			}),

			// how loud a phrase is: read eight times faster, its peak and the
			// mean of its squares
			SynthDef(\parole_meas, {
				var b = \buf.ir(0), sp = 8, len = (\dur.ir(1) / sp).max(0.01);
				var sig = PlayBuf.ar(1, b, sp * BufRateScale.ir(b), 1, 0, 0);
				var pk = Peak.ar(sig.abs);
				var ms = Integrator.ar(sig.squared * (SampleDur.ir / len), 1);
				SendReply.kr(TDelay.kr(Impulse.kr(0), len), '/parole/level', [\slot.ir(0), A2K.kr(pk), A2K.kr(ms).max(0).sqrt]);
				Line.kr(0, 0, len + 0.05, doneAction: 2);
			}),

			// the true peak of a phrase before it is raised: every sample,
			// read 64 at a time (a phrase of 7 s in 0.11 s)
			SynthDef(\parole_peak, {
				var b = \buf.ir(0), steps = (\n.ir(64).max(64) / 64).ceil;
				var dur = steps / SampleRate.ir;
				var k = Line.ar(0, steps, dur).floor * 64;
				var m = Array.fill(64, { arg j; BufRd.ar(1, b, k + j, 0, 1).abs }).reduce(\max);
				var done = TDelay.kr(Impulse.kr(0), dur + 0.005);
				SendReply.kr(done, '/parole/peak', [\id.ir(0), A2K.kr(Peak.ar(m))]);
				FreeSelf.kr(TDelay.kr(done, 0.01));
			}),

			// ------------------------------------------------------- the voice
			// as it was said: from its buffer at its own rate
			SynthDef(\parole_voice, {
				var b = \buf.ir(0), dur = \dur.ir(1).max(0.05);
				var sig = PlayBuf.ar(1, b, BufRateScale.ir(b), 1, \start.ir(0) * BufSampleRate.ir(b), 0);
				var env = EnvGen.ar(Env([0, 1, 1, 0], [0.006, (dur - 0.046).max(0.004), 0.04]), doneAction: 2);
				sig = HPF.ar(sig, 70) * env * \gain.ir(1);
				out.(Pan2.ar(sig, 0));
			}),

			// ------------------------------------------------- the instruments
			// a vibraphone: the bar's three tuned modes (1 : 4 : 10), each
			// dying sooner than the one below, struck by a mallet; the motor
			// turns the discs in the tubes (the tremolo); the damper at dur
			SynthDef(\parole_vib, {
				var f = \freq.ir(440), v = \vel.ir(0.8), dur = \dur.ir(1);
				var tw = (0.003 - (0.002 * v)).max(0.0008);
				var ds = (523.25 / f).sqrt.clip(0.45, 1.8);
				var bar = DynKlank.ar(`[[1, 3.984, 10.03], [1, 0.3 * (0.5 + v), 0.08 * v], [5.0, 1.4, 0.4]], strike.(tw), f, 0, ds);
				var trem = 1 - (\trem.ir(0.35) * (0.5 + (0.5 * SinOsc.kr(5.6, Rand(0, 6.28)))));
				var click = HPF.ar(WhiteNoise.ar, 3000) * EnvGen.ar(Env.perc(0.0003, 0.003)) * 0.03 * v;
				var damp = EnvGen.ar(Env([1, 1, 0], [dur.max(0.05), 0.15], [0, -4]), doneAction: 2);
				var sig = ((bar * trem) + click) * damp * 0.2;
				out.(Pan2.ar(sig, \pan.ir(0.15)));
			}),
			// a bowed string: the Helmholtz motion is a sawtooth; two players
			// a little apart, the bow's noise, a body's resonances (the air
			// near 290 Hz, the wood, the bridge near 3 kHz), vibrato after
			// the attack
			SynthDef(\parole_str, {
				var f = \freq.ir(440), v = \vel.ir(0.7), dur = \dur.ir(1);
				var att = 0.11 - (0.06 * v);
				var env = EnvGen.ar(Env([0, 1, 0.82, 0], [att, dur.max(0.06), 0.3], [2, -1, -3]), doneAction: 2);
				var vd = EnvGen.kr(Env([0, 0, 1], [0.2, 0.35])) * 0.0055;
				var fr = f * (1 + (SinOsc.kr(Rand(5.0, 5.6), Rand(0, 6.28)) * vd) + LFNoise1.kr(7, 0.0012));
				var saw = Saw.ar(fr) + (Saw.ar(fr * 1.0031) * 0.6);
				var bow = BPF.ar(WhiteNoise.ar, (f * 5).min(9000), 0.5) * 0.06 * (0.5 + v);
				var sig = (saw * 0.45) + bow;
				sig = LPF.ar(sig, ((f * 6) + (2000 * v)).min(11000));
				sig = BPeakEQ.ar(sig, 290, 1.2, 5);
				sig = BPeakEQ.ar(sig, 1150, 2, -3);
				sig = BPeakEQ.ar(sig, 2900, 1, 4);
				sig = HPF.ar(sig, 150) * env * 0.17;
				out.(Pan2.ar(sig, \pan.ir(0.15)));
			}),
			// a piano: ten partials of a stiff string (each a little sharp),
			// struck near an eighth of its length by a felt hammer (harder:
			// shorter contact, more highs), the higher partials dying sooner;
			// a second string a little apart on the lower ones; the damper
			SynthDef(\parole_pno, {
				var f = \freq.ir(261.6), v = \vel.ir(0.8), dur = \dur.ir(1);
				var n = (1..10);
				var ratios = n.collect({ arg k; k * (1 + (0.0004 * k * k)).sqrt });
				var amps = n.collect({ arg k; ((k * pi / 7.3).sin.abs / k) * (k ** ((v - 1) * 0.8)) });
				var decs = n.collect({ arg k; 4.2 / (1 + (0.55 * (k - 1))) });
				var tw = (0.0045 - (0.0033 * v)).max(0.0009);
				var exc = strike.(tw);
				var ds = (261.6 / f).pow(0.6).clip(0.3, 2.2);
				var s1 = DynKlank.ar(`[ratios, amps, decs], exc, f, 0, ds);
				var s2 = DynKlank.ar(`[ratios.copyRange(0, 3), amps.copyRange(0, 3), decs.copyRange(0, 3)], exc, f * 1.0008, 0, ds);
				var thump = LPF.ar(WhiteNoise.ar, 300) * EnvGen.ar(Env.perc(0.001, 0.02)) * 0.05 * v;
				var damp = EnvGen.ar(Env([1, 1, 0], [dur.max(0.05), 0.2], [0, -3]), doneAction: 2);
				var sig = (((s1 + (s2 * 0.8)) * 0.5) + thump) * damp;
				sig = LPF.ar(sig, 9000) * 0.25 * (v ** 0.7);
				out.(Pan2.ar(sig, \pan.ir(0.15)));
			}),
			// a reed: a clarinet's odd harmonics (a square), a little of the
			// even ones, brighter as the breath grows; the breath's noise
			SynthDef(\parole_reed, {
				var f = \freq.ir(440), v = \vel.ir(0.7), dur = \dur.ir(1);
				var env = EnvGen.ar(Env([0, 1, 0.85, 0], [0.045, dur.max(0.06), 0.12], [2, -0.5, -4]), doneAction: 2);
				var vd = EnvGen.kr(Env([0, 0, 1], [0.25, 0.4])) * 0.003;
				var fr = f * (1 + (SinOsc.kr(4.8, Rand(0, 6.28)) * vd) + LFNoise1.kr(5, 0.001));
				var breath = env * (0.75 + (0.25 * v));
				var src = Pulse.ar(fr, 0.5) + (Saw.ar(fr) * 0.12);
				var cut = ((f * 2.5) + (2200 * breath * v)).min(12000);
				var sig = LPF.ar(LPF.ar(src, cut), (cut * 1.6).min(16000));
				sig = sig + (BPF.ar(WhiteNoise.ar, (f * 3).min(8000), 0.6) * 0.035 * breath);
				sig = BPeakEQ.ar(sig, 1500, 1.5, 3);
				sig = HPF.ar(sig, 120) * env * 0.14;
				out.(Pan2.ar(sig, \pan.ir(0.15)));
			}),

			// ------------------------------------------------------ the chords
			// a pad: two saws a note, one each side, a filter that opens
			SynthDef(\parole_pad, {
				var fs = [\f1.ir(220), \f2.ir(0), \f3.ir(0), \f4.ir(0)], v = \vel.ir(0.7), dur = \dur.ir(2);
				var l = 0, r = 0, sig, cut;
				var env = EnvGen.ar(Env([0, 1, 0.85, 0], [0.4, dur.max(0.1), 1.0], [2, -1, -4]), doneAction: 2);
				fs.do({ arg fr;
					var on = fr > 1, ff = fr.max(20);
					l = l + (Saw.ar(ff * 0.9975) * on);
					r = r + (Saw.ar(ff * 1.0025) * on);
				});
				cut = (700 + (1500 * v)) * (1 + (0.6 * EnvGen.kr(Env([0, 1, 0.5], [0.6, dur.max(0.1)]))));
				sig = LPF.ar(LPF.ar([l, r], cut), cut * 1.5);
				sig = HPF.ar(sig, 140);
				out.(sig * env * 0.045);
			}),
			// an electric piano: a tine and its tone bar (a sine, phase
			// modulated by itself as it is struck), the tine's bark, the
			// suitcase's tremolo from side to side
			SynthDef(\parole_ep, {
				var fs = [\f1.ir(220), \f2.ir(0), \f3.ir(0), \f4.ir(0)], v = \vel.ir(0.7), dur = \dur.ir(2);
				var sig = 0;
				var idx = EnvGen.kr(Env([(1.2 * v) + 0.3, 0.15], [0.9], -4));
				var damp = EnvGen.ar(Env([1, 1, 0], [dur.max(0.05), 0.25], [0, -3]), doneAction: 2);
				fs.do({ arg fr;
					var on = fr > 1, ff = fr.max(20);
					var tone = SinOsc.ar(ff, SinOsc.ar(ff, 0, idx));
					var bark = SinOsc.ar((ff * 7).min(12000)) * EnvGen.ar(Env.perc(0.0005, 0.04)) * 0.25 * v;
					var dec = EnvGen.ar(Env.perc(0.002, (3.2 * (300 / ff).sqrt).clip(0.8, 5), 1, -4));
					sig = sig + (((tone * dec) + bark) * on);
				});
				sig = sig * damp * 0.07 * (v ** 0.6);
				out.(Pan2.ar(sig, SinOsc.kr(3.5, 0, 0.35)));
			}),
			// a harmonium: free reeds (narrow pulses), the bellows' breath
			SynthDef(\parole_org, {
				var fs = [\f1.ir(220), \f2.ir(0), \f3.ir(0), \f4.ir(0)], v = \vel.ir(0.7), dur = \dur.ir(2);
				var sig = 0;
				var env = EnvGen.ar(Env([0, 1, 0.9, 0], [0.12, dur.max(0.1), 0.3], [2, 0, -3]), doneAction: 2);
				fs.do({ arg fr;
					var on = fr > 1, ff = fr.max(20);
					sig = sig + ((((Pulse.ar(ff, 0.3) * 0.5) + (Pulse.ar(ff * 1.002, 0.3) * 0.35)) + (Saw.ar(ff * 2.001) * 0.12)) * on);
				});
				sig = BPF.ar(sig, 1100, 1.2, 0.6) + LPF.ar(sig, 2400, 0.5);
				sig = HPF.ar(sig, 120) * env * (1 + LFNoise1.kr(1.5, 0.05)) * 0.05 * (0.6 + (0.4 * v));
				out.([sig, DelayN.ar(sig, 0.02, 0.011)]);
			}),

			// -------------------------------------------------------- the bass
			// a finger on a string: twelve partials, a little stiff, plucked
			// a sixth of the way from the bridge and heard at a pickup near it
			SynthDef(\parole_bass, {
				var f = \freq.ir(55), v = \vel.ir(0.8), dur = \dur.ir(0.3);
				var exc = LPF.ar(Impulse.ar(0), 900 + (2600 * v));
				var parts = Array.fill(12, { arg i;
					var n = i + 1;
					var fn = f * n * (1 + (0.00018 * n * n)).sqrt;
					var a = ((((n * pi * 0.17).sin.abs * (n * pi * 0.2).sin.abs) + 0.02) / (n ** 0.9)) + (n == 1).if(0.25, 0);
					Ringz.ar(exc, fn.min(15000), (2.8 * (55 / f).sqrt.min(1.6)) / (1 + (0.35 * i)), a)
				});
				var thump = LPF.ar(WhiteNoise.ar, 400) * EnvGen.ar(Env.perc(0.001, 0.012)) * 0.3;
				var env = EnvGen.ar(Env([0, 1, 1, 0], [0.001, dur, 0.07], [0, 0, -3]), doneAction: 2)
					* EnvGen.kr(Env.asr(0, 1, 0.03), \gate.kr(1), doneAction: 2);
				var sig = ((Mix(parts) * 0.9) + thump) * env * (v ** 0.8);
				out.(Pan2.ar((sig * 1.3).tanh * 0.7, 0));
			}),

			// -------------------------------------------------------- the kit
			// a kick: the skin's fundamental bent down after the strike, two
			// upper modes, the beater
			SynthDef(\parole_kick, {
				var v = \vel.ir(0.8), f0 = 52;
				var bend = EnvGen.kr(Env([1.7, 1.0], [0.045], -5));
				var body = SinOsc.ar(f0 * bend, 0.5pi) * EnvGen.ar(Env.perc(0.001, 0.38, 1, -5));
				var m2 = SinOsc.ar(f0 * 1.594 * bend) * EnvGen.ar(Env.perc(0.001, 0.08)) * 0.3;
				var m3 = SinOsc.ar(f0 * 2.136 * bend) * EnvGen.ar(Env.perc(0.001, 0.045)) * 0.18;
				var click = HPF.ar(BPF.ar(WhiteNoise.ar, 3200, 1.2), 1200) * EnvGen.ar(Env.perc(0.0003, 0.005)) * (0.3 + (0.6 * v));
				var thud = LPF.ar(WhiteNoise.ar, 500) * EnvGen.ar(Env.perc(0.001, 0.02)) * 0.35;
				var sig = (body + m2 + m3 + click + thud) * (v ** 1.2);
				sig = (sig * 1.4).tanh * 0.75;
				Line.kr(0, 0, 0.55, doneAction: 2);
				out.(Pan2.ar(sig, 0));
			}),
			// a snare: the batter head's modes, the shell, the wires, the stick
			SynthDef(\parole_snare, {
				var v = \vel.ir(0.8), f0 = 190;
				var exc = LPF.ar(Impulse.ar(0), 2500 + (7000 * v));
				var head = Mix(Ringz.ar(exc, f0 * bessel, [0.2, 0.13, 0.1, 0.09, 0.07, 0.06, 0.05, 0.04],
					[1, 0.8, 0.6, 0.5, 0.45, 0.4, 0.3, 0.25]));
				var shell = Mix(Ringz.ar(exc, [430, 860], 0.05, [0.3, 0.15]));
				var hn = WhiteNoise.ar;
				var wires = BPF.ar(HPF.ar(hn, 1800), 5200, 1.6) * ((Amplitude.ar(head, 0.001, 0.07) * 1.2)
					+ EnvGen.ar(Env.perc(0.001, 0.13 + (0.06 * v), 1, -4)));
				var stick = HPF.ar(hn, 2500) * EnvGen.ar(Env.perc(0.0003, 0.004)) * 0.4;
				var sig = (((head * 0.5) + shell) * (v ** 1.4)) + (wires * 0.9 * (v ** 0.9)) + (stick * v);
				sig = (sig * 1.2).tanh * 0.6;
				Line.kr(0, 0, 0.6, doneAction: 2);
				out.(Pan2.ar(sig, 0.05));
			}),
			// a cross-stick: the stick laid on the head, its end on the rim
			SynthDef(\parole_rim, {
				var v = \vel.ir(0.8);
				var exc = LPF.ar(Impulse.ar(0), 9000);
				var sig = Mix(Ringz.ar(exc, [1650, 2580, 3900], [0.045, 0.03, 0.02], [1, 0.6, 0.35]))
					+ (Ringz.ar(exc, 430, 0.035) * 0.6);
				Line.kr(0, 0, 0.2, doneAction: 2);
				out.(Pan2.ar(sig * v * 0.4, -0.15));
			}),
			// a hi-hat: six square waves at inharmonic ratios beat into a
			// metallic hiss, closed
			SynthDef(\parole_hat, {
				var v = \vel.ir(0.6);
				var sq = Mix(LFPulse.ar([205.35, 304.41, 369.64, 522.71, 540.54, 812.21] * 1.4, 0, 0.5)) - 3;
				var metal = BPF.ar(sq, 9800, 0.6) + (BPF.ar(sq, 7100, 0.9) * 0.5);
				var air = HPF.ar(WhiteNoise.ar, 7000) * 0.4;
				var env = EnvGen.ar(Env.perc(0.0008, 0.05, 1, -5), doneAction: 2);
				var sig = HPF.ar(metal + air, 6000) * env * v * 0.45;
				out.(Pan2.ar(sig, -0.25));
			}),
			// a shaker: seeds thrown, then caught
			SynthDef(\parole_shaker, {
				var v = \vel.ir(0.6);
				var sig = BPF.ar(WhiteNoise.ar, 6500, 1.1) * EnvGen.ar(Env([0, 1, 0], [0.012, 0.06], [2, -4]), doneAction: 2);
				out.(Pan2.ar(sig * v * 0.7, 0.3));
			}),

			// ------------------------------------------------- the demo voice
			// a buzz (a band-limited sawtooth: the glottal pulse's slope and
			// the lips' radiation) and breath, through four resonators in
			// cascade (each a two-pole low-pass, unity at DC: the formants
			// come out with their natural levels, as in Klatt's synthesizer);
			// noise through a band-pass for the consonants
			SynthDef(\parole_speak, {
				var fl = \flag.kr(0.04);
				var f0 = \f0.kr(120).lag(0.05);
				var fr = f0 * (1 + LFNoise1.kr(5, 0.004) + LFNoise2.kr(1.3, 0.006));
				var av = \av.kr(0).lag(0.012), ah = \ah.kr(0).lag(0.01), an = \an.kr(0).lag(0.006);
				var f1 = \f1.kr(500).lag(fl), f2 = \f2.kr(1500).lag(fl), f3 = \f3.kr(2500).lag(fl);
				var glot = OnePole.ar(Saw.ar(fr), 0.25) * av;
				var breath = WhiteNoise.ar * (ah + (av * 0.025 * LFPulse.ar(fr, 0, 0.4)));
				var vt = RLPF.ar(glot + (breath * 0.6), f1.clip(150, 1200), (80 / f1).clip(0.03, 1));
				var fric = BPF.ar(WhiteNoise.ar, \nf.kr(5000).lag(0.01).clip(200, 12000), \nrq.kr(0.6).lag(0.01).clip(0.05, 2)) * an;
				var env = EnvGen.kr(Env.asr(0.005, 1, 0.08), \gate.kr(1), doneAction: 2);
				var sig;
				vt = RLPF.ar(vt, f2.clip(500, 3200), (100 / f2).clip(0.02, 1));
				vt = RLPF.ar(vt, f3.clip(1200, 4000), (150 / f3).clip(0.02, 1));
				vt = RLPF.ar(vt, 3500, 0.08);
				sig = HPF.ar((vt * 0.15) + (fric * 0.5), 70) * env;
				sig = (sig * 2).tanh * 0.5;
				Out.ar(\out.ir(0), sig);
				Out.ar(\room.ir(0), (sig * \hear.ir(0.6)).dup);
				Out.ar(\fx.ir(0), (sig * \hear.ir(0.6) * 0.15).dup);
			}),

			// ------------------------------------------------------- the master
			// the voice and the band: the band dips a little under the voice
			// (duck), shelves, a gentle compressor, a reverb fed by the sends,
			// the limiter
			SynthDef(\parole_master, {
				var vg = \voice.kr(1).lag(0.1), bg = \band.kr(1).lag(0.1);
				var voice = In.ar(\vin.kr(0), 2) * vg;
				var band = In.ar(\bin.kr(0), 2) * bg;
				var vs = In.ar(\vsend.kr(0), 2) * vg;
				var bs = In.ar(\bsend.kr(0), 2) * bg;
				// (Amplitude.kr on an audio input runs its times 64 times too fast)
				var vl = A2K.kr(Amplitude.ar(voice[0].abs.max(voice[1].abs), 0.01, 0.3));
				var duck = Lag.kr(1 - ((vl / 0.06).clip(0, 1) * \duck.kr(0.35).clip(0, 1) * 0.5), 0.05);
				var comp = \comp.kr(0.3).lag(0.1).clip(0, 1);
				var sig, thresh, slope, makeup, verb;
				band = band * duck;
				bs = bs * duck;
				sig = voice + band;
				sig = BLowShelf.ar(sig, 120, 1, \bass.kr(0).lag(0.1).clip(-15, 15));
				sig = BHiShelf.ar(sig, 5000, 1, \treble.kr(0).lag(0.1).clip(-15, 15));
				thresh = (-30 * comp).dbamp;
				slope = 1 / (1 + (5 * comp));
				makeup = thresh.pow((slope - 1) * 0.6);
				sig = Compander.ar(sig, sig[0].abs.max(sig[1].abs), thresh, 1, slope, 0.008, 0.15) * makeup;
				verb = FreeVerb2.ar(vs[0] + bs[0], vs[1] + bs[1], 1, \room.kr(0.6).clip(0, 1), \damp.kr(0.5).clip(0, 1));
				sig = sig + (verb * \space.kr(0.3));
				// the trim: to be measured in the browser (aim RMS 0.07-0.12)
				sig = Limiter.ar(LeakDC.ar(sig) * \level.kr(1).lag(0.1) * 0.8, 0.95, 0.01);
				Out.ar(\out.kr(0), sig);
			})
		]
	}

	alloc {
		var s = context.server;
		Engine_Parole.defs.do(_.add);
		sr = s.sampleRate ? 48000;
		ringFrames = (ringSecs * sr).asInteger;
		phraseFrames = (phraseSecs * sr).asInteger;
		ring = Buffer.alloc(s, ringFrames, 1);
		phr = Array.fill(2, { Buffer.alloc(s, phraseFrames, 1) });
		s.sync;
		vBus = Bus.audio(s, 2);
		bBus = Bus.audio(s, 2);
		vSend = Bus.audio(s, 2);
		bSend = Bus.audio(s, 2);
		demoBus = Bus.audio(s, 1);
		grpS = Group.head(context.xg);
		ear = Synth.after(grpS, \parole_ear, [\demo, demoBus, \ring, ring]);
		grpN = Group.after(ear);
		master = Synth.tail(context.xg, \parole_master, [\vin, vBus, \bin, bBus, \vsend, vSend, \bsend, bSend,
			\out, context.out_b]);
		// 0 voice 1 melody 2 chords 3 bass 4 drums
		amps = [1, 1, 1, 1, 1];
		sends = [0.1, 0.25, 0.35, 0.03, 0.08];
		lua = NetAddr("127.0.0.1", 10111);
		osc = [
			OSCFunc({ arg msg; lua.sendMsg('/parole/f', *msg[3..]) }, '/parole/f'),
			OSCFunc({ arg msg; lua.sendMsg('/parole/level', *msg[3..]) }, '/parole/level')
		];

		// a phrase out of the ring: the copy is done by the server in its own
		// time; the script hears /parole/took once it is. A phrase from the
		// microphone is raised first (never the demo voice's), and the
		// script told by how much: its level measure (meas) comes after.
		this.addCommand("take", "iff", { arg msg;
			var slot = msg[1].asInteger.clip(0, 1), pos = msg[2], dur = msg[3].clip(0.05, phraseSecs);
			Routine.run({
				var n = (dur * sr).asInteger.min(phraseFrames), a = (pos * sr).asInteger.wrap(0, ringFrames), first, g = 1;
				phr[slot].fill(0, phraseFrames, 0);
				if (a + n <= ringFrames) {
					ring.copyData(phr[slot], 0, a, n);
				} {
					first = ringFrames - a;
					ring.copyData(phr[slot], 0, a, first);
					ring.copyData(phr[slot], first, 0, n - first);
				};
				context.server.sync;
				if (micOn) { g = this.raise(phr[slot], n) };
				lua.sendMsg('/parole/took', slot, n / sr, g);
			}, clock: SystemClock);
		});

		this.addCommand("meas", "if", { arg msg;
			var slot = msg[1].asInteger.clip(0, 1);
			Synth.tail(grpN, \parole_meas, [\buf, phr[slot], \slot, slot, \dur, msg[2].clip(0.05, phraseSecs)]);
		});

		this.addCommand("voice", "ifff", { arg msg;
			var slot = msg[1].asInteger.clip(0, 1);
			Synth.tail(grpN, \parole_voice, [\buf, phr[slot], \start, msg[2].clip(0, phraseSecs), \dur, msg[3].clip(0.05, phraseSecs),
				\gain, msg[4].clip(0, 60), \out, vBus, \fx, vSend, \amp, amps[0], \send, sends[0]]);
		});

		this.addCommand("note", "ifff", { arg msg;
			var i = msg[1].asInteger.clip(0, 3);
			Synth.tail(grpN, [\parole_vib, \parole_str, \parole_pno, \parole_reed][i],
				[\freq, msg[2].clip(20, 5000), \vel, msg[3].clip(0, 1.5), \dur, msg[4].clip(0.02, 8),
					\out, bBus, \fx, bSend, \amp, amps[1], \send, sends[1]]);
		});

		this.addCommand("chord", "iffffff", { arg msg;
			var i = msg[1].asInteger.clip(0, 2);
			Synth.tail(grpN, [\parole_pad, \parole_ep, \parole_org][i],
				[\f1, msg[2].clip(0, 5000), \f2, msg[3].clip(0, 5000), \f3, msg[4].clip(0, 5000), \f4, msg[5].clip(0, 5000),
					\vel, msg[6].clip(0, 1.5), \dur, msg[7].clip(0.05, 16),
					\out, bBus, \fx, bSend, \amp, amps[2], \send, sends[2]]);
		});

		this.addCommand("bass", "fff", { arg msg;
			var f = msg[1].clip(20, 2000), vel = msg[2].clip(0, 1.5), dur = msg[3].clip(0.02, 8);
			if (bassNode.notNil and: { SystemClock.seconds < bassUntil }) { bassNode.set(\gate, 0) };
			bassUntil = SystemClock.seconds + dur + 0.15;
			bassNode = Synth.tail(grpN, \parole_bass, [\freq, f, \vel, vel, \dur, dur,
				\out, bBus, \fx, bSend, \amp, amps[3], \send, sends[3]]);
		});

		this.addCommand("drum", "if", { arg msg;
			var v = msg[1].asInteger.clip(0, 4);
			Synth.tail(grpN, [\parole_kick, \parole_snare, \parole_rim, \parole_hat, \parole_shaker][v],
				[\vel, msg[2].clip(0, 1.5), \out, bBus, \fx, bSend, \amp, amps[4], \send, sends[4]]);
		});

		this.addCommand("speaker", "if", { arg msg;
			if (msg[1].asInteger > 0) {
				if (speaker.isNil) {
					speaker = Synth.head(grpS, \parole_speak, [\out, demoBus, \room, vBus, \fx, vSend, \hear, msg[2].clip(0, 2)]);
				};
			} {
				if (speaker.notNil) { speaker.set(\gate, 0); speaker = nil };
			};
		});
		this.addCommand("say", "ffffffffff", { arg msg;
			if (speaker.notNil) {
				speaker.set(\f0, msg[1].clip(40, 800), \f1, msg[2], \f2, msg[3], \f3, msg[4],
					\av, msg[5].clip(0, 1.5), \ah, msg[6].clip(0, 1), \an, msg[7].clip(0, 1),
					\nf, msg[8], \nrq, msg[9], \flag, msg[10].clip(0.002, 0.3));
			};
		});

		this.addCommand("amp", "if", { arg msg;
			var g = msg[1].asInteger;
			if (g >= 0 and: { g < 5 }) { amps[g] = msg[2].clip(0, 4) };
		});
		this.addCommand("send", "if", { arg msg;
			var g = msg[1].asInteger;
			if (g >= 0 and: { g < 5 }) { sends[g] = msg[2].clip(0, 1) };
		});
		this.addCommand("mix", "ff", { arg msg; master.set(\voice, msg[1].clip(0, 4), \band, msg[2].clip(0, 4)) });
		this.addCommand("hush", "", { grpN.set(\fade, 0) });

		this.addCommand("mic", "i", { arg msg; micOn = msg[1] > 0; ear.set(\mic, msg[1].clip(0, 1)) });
		this.addCommand("micgain", "f", { arg msg; ear.set(\micgain, msg[1].clip(0, 16)) });

		this.addCommand("keep", "isf", { arg msg;
			var slot = msg[1].asInteger.clip(0, 1);
			var n = (msg[3].clip(0.05, phraseSecs) * sr).asInteger.min(phraseFrames);
			phr[slot].write(msg[2].asString, "wav", "int16", n, 0);
		});
		this.addCommand("recall", "is", { arg msg;
			var slot = msg[1].asInteger.clip(0, 1), path = msg[2].asString;
			Routine.run({
				phr[slot].fill(0, phraseFrames, 0);
				phr[slot].read(path, 0, phraseFrames, 0);
				context.server.sync;
				// (a kept phrase was raised when it was taken)
				lua.sendMsg('/parole/took', slot, -1, 1);
			}, clock: SystemClock);
		});

		this.addCommand("fx", "sf", { arg msg;
			var k = msg[1].asSymbol;
			if ([\comp, \bass, \treble, \room, \damp, \duck].includes(k)) { master.set(k, msg[2]) };
		});
		this.addCommand("space", "f", { arg msg; master.set(\space, msg[1].clip(0, 1)) });
		this.addCommand("level", "f", { arg msg; master.set(\level, msg[1].clip(0, 2)) });
	}

	// a phrase from the microphone, up to takeLevel: its peak measured on the
	// server, then the whole buffer scaled there (b_gen normalize; past the
	// phrase the buffer is silence). Called from a Routine; answers the gain.
	raise { arg buf, n;
		var id = UniqueID.next, peak, t0 = Main.elapsedTime, f, g = 1;
		f = OSCFunc({ arg msg; if (msg[3].asInteger == id) { peak = msg[4] } }, '/parole/peak');
		Synth.tail(grpN, \parole_peak, [\buf, buf, \n, n, \id, id]);
		while { peak.isNil and: { Main.elapsedTime - t0 < 1.5 } } { 0.01.wait };
		f.free;
		if (peak.notNil and: { peak > 1e-6 }) {
			g = (takeLevel / peak).clip(1, maxLift);
			if (g > 1.06) { buf.normalize(peak * g); context.server.sync } { g = 1 };
		};
		^g
	}

	free {
		if (osc.notNil) { osc.do(_.free); osc = nil };
		if (master.notNil) { master.free; master = nil };
		if (ear.notNil) { ear.free; ear = nil };
		if (grpN.notNil) { grpN.free; grpN = nil };
		if (grpS.notNil) { grpS.free; grpS = nil; speaker = nil };
		[vBus, bBus, vSend, bSend, demoBus].do({ arg b; if (b.notNil) { b.free } });
		if (ring.notNil) { ring.free; ring = nil };
		if (phr.notNil) { phr.do({ arg b; if (b.notNil) { b.free } }); phr = nil };
	}
}
