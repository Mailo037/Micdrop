// Pair a playback endpoint with the recording endpoint exposed to games.
#[cfg(windows)]
pub fn detect() -> Option<(String, String)> {
    use cpal::traits::{DeviceTrait, HostTrait};
    let cable = |name: &str, prefix: &str| {
        let n = name.to_ascii_lowercase();
        n.starts_with(prefix) && n.contains("vb-audio")
    };
    let output = crate::audio::devices()
        .into_iter()
        .find(|name| cable(name, "cable input"))?;
    let input = cpal::default_host()
        .input_devices()
        .ok()?
        .filter_map(|d| d.name().ok())
        .find(|name| cable(name, "cable output"))?;
    Some((output, input))
}

#[cfg(target_os = "linux")]
pub struct Modules(Vec<u32>);

#[cfg(target_os = "linux")]
impl Drop for Modules {
    fn drop(&mut self) {
        for id in self.0.drain(..).rev() {
            let _ = std::process::Command::new("pactl")
                .arg("unload-module")
                .arg(id.to_string())
                .status();
        }
    }
}

#[cfg(target_os = "linux")]
impl Modules {
    fn load(&mut self, args: &[&str]) -> Option<()> {
        let result = std::process::Command::new("pactl")
            .arg("load-module")
            .args(args)
            .output()
            .ok()?;
        if !result.status.success() {
            return None;
        }
        self.0
            .push(String::from_utf8(result.stdout).ok()?.trim().parse().ok()?);
        Some(())
    }
    // Called before starting any worker threads. Never change the system default.
    pub fn create() -> Option<Self> {
        if std::env::var("MICDROP_VIRTUAL").as_deref() == Ok("1") {
            return Some(Self(vec![]));
        }
        if !crate::audio::devices().iter().any(|d| d == "pulse") {
            return None;
        }
        let mut modules = Self(vec![]);
        let sink = format!("micdrop_{}", std::process::id());
        modules.load(&[
            "module-null-sink",
            &format!("sink_name={sink}"),
            "sink_properties=device.description=Micdrop",
            "rate=48000",
            "channels=1",
            "channel_map=mono",
        ])?;
        modules.load(&[
            "module-remap-source",
            &format!("master={sink}.monitor"),
            &format!("source_name={sink}_mic"),
            "source_properties=device.description=Micdrop",
        ])?;
        std::env::set_var("PULSE_SINK", sink);
        Some(modules)
    }
}
