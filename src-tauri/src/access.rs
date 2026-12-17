use crate::Shared;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{collections::BTreeMap, io::Write, path::PathBuf, time::Instant};

#[derive(Serialize, Deserialize, Clone)]
pub struct Device {
    pub name: String,
    pub blocked: bool,
}
pub struct Access {
    file: PathBuf,
    known: BTreeMap<String, Device>,
    pending: BTreeMap<String, (String, Instant)>,
}
impl Access {
    pub fn load(file: PathBuf) -> std::io::Result<Self> {
        let known = if file.exists() {
            serde_json::from_slice(&std::fs::read(&file)?)?
        } else {
            BTreeMap::new()
        };
        Ok(Self {
            file,
            known,
            pending: BTreeMap::new(),
        })
    }
    fn prune(&mut self) {
        self.pending
            .retain(|_, (_, time)| time.elapsed().as_secs() < 60)
    }
    pub fn request(&mut self, id: &str, name: &str) -> &'static str {
        self.prune();
        let label = match name {
            "iPhone" | "iPad" | "Android" | "Windows" | "Mac" | "Linux" => name,
            _ => "Browser",
        };
        if let Some(device) = self.known.get(id).cloned() {
            // Older pages sent "Linux" for Android phones. Keep the label current.
            if device.name != label {
                let _ = self.set(id.to_string(), device.blocked, Some(label));
            }
            return if device.blocked { "blocked" } else { "allowed" };
        }
        if self.pending.len() >= 8 {
            return "busy";
        }
        self.pending
            .insert(id.to_string(), (label.into(), Instant::now()));
        "pending"
    }
    pub fn allowed(&self, id: &str) -> bool {
        self.known.get(id).is_some_and(|d| !d.blocked)
    }
    pub fn waiting(&mut self, id: &str) -> bool {
        self.prune();
        self.pending.contains_key(id)
    }
    fn set(&mut self, id: String, blocked: bool, label: Option<&str>) -> Result<(), String> {
        self.prune();
        let name = label
            .map(str::to_owned)
            .or_else(|| self.known.get(&id).map(|d| d.name.clone()))
            .or_else(|| self.pending.get(&id).map(|(n, _)| n.clone()))
            .ok_or("Request expired.")?;
        let mut next = self.known.clone();
        next.insert(id.clone(), Device { name, blocked });
        let mut temp = tempfile::NamedTempFile::new_in(self.file.parent().unwrap())
            .map_err(|e| e.to_string())?;
        temp.write_all(&serde_json::to_vec(&next).unwrap())
            .map_err(|e| e.to_string())?;
        temp.persist(&self.file).map_err(|e| e.to_string())?;
        self.known = next;
        self.pending.remove(&id);
        Ok(())
    }
}
pub fn identity(key: &str) -> Option<String> {
    if key.len() != 64 || !key.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    Some(hex::encode(Sha256::digest(key.as_bytes())))
}

#[tauri::command]
pub fn permissions(state: tauri::State<Shared>) -> Vec<(String, String, &'static str)> {
    let mut access = state.access.lock().unwrap();
    access.prune();
    let session = state.session.lock().unwrap();
    access
        .pending
        .iter()
        .map(|(id, (name, _))| (id.clone(), name.clone(), "Pending"))
        .chain(access.known.iter().map(|(id, d)| {
            (
                id.clone(),
                d.name.clone(),
                if d.blocked {
                    "Blocked"
                } else if session.peer == *id {
                    "Connected"
                } else {
                    "Allowed"
                },
            )
        }))
        .collect()
}
#[tauri::command]
pub fn permit(id: String, blocked: bool, state: tauri::State<Shared>) -> Result<(), String> {
    let mut access = state.access.lock().unwrap();
    access.set(id.clone(), blocked, None)?;
    if blocked && state.session.lock().unwrap().peer == id {
        state.generation.send_modify(|g| *g += 1)
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn permission_survives_restart() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("devices.json");
        let mut a = Access::load(path.clone()).unwrap();
        let id = identity(&"1".repeat(64)).unwrap();
        assert_eq!(a.request(&id, "iPhone"), "pending");
        assert!(!a.allowed(&id));
        a.set(id.clone(), false, None).unwrap();
        assert!(Access::load(path.clone()).unwrap().allowed(&id));
        a.set(id.clone(), true, None).unwrap();
        let mut a = Access::load(path).unwrap();
        assert_eq!(a.request(&id, "iPhone"), "blocked");
        assert_eq!(a.request("other", "iPhone"), "pending");
        a.set(id.clone(), false, None).unwrap();
        assert!(a.allowed(&id));
    }
}
