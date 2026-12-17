use cpal::{
    traits::{DeviceTrait, HostTrait, StreamTrait},
    *,
};
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

#[derive(Default)]
pub struct Buffer {
    pub samples: VecDeque<f32>,
    pub peak: f32,
    playing: bool,
}

#[tauri::command]
pub fn devices() -> Vec<String> {
    default_host()
        .output_devices()
        .into_iter()
        .flatten()
        .filter_map(|d| d.name().ok())
        .collect()
}

pub fn start(name: &str, buffer: Arc<Mutex<Buffer>>) -> Result<(Stream, u32), String> {
    let host = default_host();
    let device = if name.is_empty() {
        host.default_output_device()
    } else {
        host.output_devices()
            .map_err(|e| e.to_string())?
            .find(|d| d.name().ok().as_deref() == Some(name))
    }
    .ok_or("No audio output available.")?;
    let supported = device.default_output_config().map_err(|e| e.to_string())?;
    let config = supported.config();
    let open = |config: &StreamConfig| match supported.sample_format() {
        SampleFormat::F32 => run::<f32>(&device, config, buffer.clone()),
        SampleFormat::I16 => run::<i16>(&device, config, buffer.clone()),
        SampleFormat::U16 => run::<u16>(&device, config, buffer.clone()),
        SampleFormat::I32 => run::<i32>(&device, config, buffer.clone()),
        _ => Err(BuildStreamError::StreamConfigNotSupported),
    };
    let mut fast = config.clone();
    let target = config.sample_rate.0 / 100;
    fast.buffer_size = BufferSize::Fixed(match supported.buffer_size() {
        SupportedBufferSize::Range { min, max } => target.clamp(*min, *max),
        SupportedBufferSize::Unknown => target,
    });
    let stream = open(&fast)
        .or_else(|_| open(&config))
        .map_err(|e| e.to_string())?;
    stream.play().map_err(|e| e.to_string())?;
    Ok((stream, config.sample_rate.0))
}

fn run<T: SizedSample + FromSample<f32>>(
    dev: &Device,
    config: &StreamConfig,
    buffer: Arc<Mutex<Buffer>>,
) -> Result<Stream, BuildStreamError> {
    let channels = config.channels as usize;
    let prefill = config.sample_rate.0 as usize / 80;
    dev.build_output_stream(
        config,
        move |output: &mut [T], _| {
            output.fill(T::EQUILIBRIUM);
            if let Ok(mut b) = buffer.try_lock() {
                if !b.playing && b.samples.len() < prefill.max(output.len() / channels) {
                    return;
                }
                b.playing = true;
                for frame in output.chunks_mut(channels) {
                    if let Some(v) = b.samples.pop_front() {
                        frame.fill(T::from_sample(v))
                    } else {
                        b.playing = false;
                        break;
                    }
                }
            }
        },
        |e| eprintln!("{e}"),
        None,
    )
}
