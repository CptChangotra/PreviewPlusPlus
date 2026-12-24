use web_sys::AudioContext;

/// How long and how loud. It should be heard, but not by the neighbours.
const SECONDS: f64 = 0.12;
const VOLUME: f32 = 0.08;

thread_local! {
    /// A page may only have a few of them.
    static SPEAKER: Option<AudioContext> = AudioContext::new().ok();
}

/// What terminals call the bell.
pub fn beep() {
    // Without sound the bell is simply not heard.
    let _ = SPEAKER.with(|speaker| {
        let Some(speaker) = speaker else { return Ok(()) };
        let (tone, volume) = (speaker.create_oscillator()?, speaker.create_gain()?);
        let end = speaker.current_time() + SECONDS;
        tone.frequency().set_value(660.0);
        volume.gain().set_value(VOLUME);
        // Stopping at full volume would click.
        volume.gain().linear_ramp_to_value_at_time(0.0, end)?;
        tone.connect_with_audio_node(&volume)?.connect_with_audio_node(&speaker.destination())?;
        tone.start()?;
        tone.stop_with_when(end)
    });
}
