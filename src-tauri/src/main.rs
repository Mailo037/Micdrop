#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod audio;
mod tls;
use axum::{
    extract::{
        ws::{Message, WebSocketUpgrade},
        State,
    },
    response::{Html, IntoResponse},
    routing::get,
    Router,
};
use std::{
    net::{TcpListener, UdpSocket},
    path::PathBuf,
    sync::{mpsc, Arc, Mutex},
};
use tauri::Manager;
use tokio::sync::watch;

type Output = (String, mpsc::Sender<Result<u32, String>>);
struct Receiver {
    url: String,
    token: String,
    directory: PathBuf,
    audio: Arc<Mutex<audio::Buffer>>,
    output: mpsc::Sender<Output>,
    session: Mutex<Session>,
    generation: watch::Sender<u64>,
}
#[derive(Default)]
struct Session {
    connected: bool,
    muted: bool,
    rate: u32,
    device: String,
}
type Shared = Arc<Receiver>;

#[tauri::command]
fn status(state: tauri::State<Shared>) -> (String, bool, bool, f32, u32) {
    let session = state.session.lock().unwrap();
    let mut audio = state.audio.lock().unwrap();
    (
        state.url.clone(),
        session.connected,
        session.muted,
        std::mem::take(&mut audio.peak),
        session.rate,
    )
}
#[tauri::command]
fn disconnect(state: tauri::State<Shared>) {
    state.generation.send_modify(|g| *g += 1);
}
#[tauri::command]
fn choose(name: String, state: tauri::State<Shared>) -> Result<(), String> {
    let mut session = state.session.lock().unwrap();
    if session.connected {
        return Err("Disconnect first.".into());
    }
    session.device = name;
    Ok(())
}
#[tauri::command]
fn export_cert(app: tauri::AppHandle, state: tauri::State<Shared>) -> Result<String, String> {
    let path = app
        .path()
        .download_dir()
        .map_err(|e| e.to_string())?
        .join(format!("Micdrop-{}.cer", rand::random::<u32>()));
    std::fs::copy(state.directory.join("Micdrop.cer"), &path).map_err(|e| e.to_string())?;
    Ok(path.display().to_string())
}

async fn socket(ws: WebSocketUpgrade, State(state): State<Shared>) -> impl IntoResponse {
    ws.max_message_size(8192)
        .on_upgrade(move |ws| receive(ws, state))
}
async fn receive(mut ws: axum::extract::ws::WebSocket, state: Shared) {
    let mut generation = state.generation.subscribe();
    let Ok(Some(Ok(Message::Text(token)))) =
        tokio::time::timeout(std::time::Duration::from_secs(5), ws.recv()).await
    else {
        return;
    };
    if token.as_str() != state.token {
        return;
    }
    let device = {
        let mut session = state.session.lock().unwrap();
        if session.connected {
            return;
        }
        session.connected = true;
        session.device.clone()
    };
    let (tx, rx) = mpsc::channel();
    let _ = state.output.send((device, tx));
    let result = tokio::task::spawn_blocking(move || rx.recv()).await;
    if let Ok(Ok(Ok(rate))) = result {
        state.session.lock().unwrap().rate = rate;
        let _ = ws.send(Message::Text(rate.to_string().into())).await;
        loop {
            let msg = tokio::select! {
            _=generation.changed()=>break,
            msg=tokio::time::timeout(std::time::Duration::from_secs(8),ws.recv())=>msg
            };
            match msg {
                Ok(Some(Ok(Message::Binary(data)))) => {
                    let mut audio = state.audio.lock().unwrap();
                    for s in data.chunks_exact(2) {
                        let v = i16::from_le_bytes([s[0], s[1]]) as f32 / 32768.;
                        audio.peak = audio.peak.max(v.abs());
                        audio.samples.push_back(v);
                    }
                    // Discard stale audio after a network stall.
                    if audio.samples.len() > rate as usize / 10 {
                        let skip = audio.samples.len() - rate as usize / 40;
                        audio.samples.drain(..skip);
                    }
                }
                Ok(Some(Ok(Message::Text(t)))) => {
                    if t == "mute" || t == "live" {
                        state.session.lock().unwrap().muted = t == "mute";
                        *state.audio.lock().unwrap() = Default::default();
                    }
                }
                _ => break,
            }
        }
    } else {
        let _ = ws.send(Message::Text("output".into())).await;
    }
    let _ = state.output.send(("\0".into(), mpsc::channel().0));
    *state.audio.lock().unwrap() = Default::default();
    let mut session = state.session.lock().unwrap();
    session.connected = false;
    session.muted = false;
    session.rate = 0;
}

macro_rules! asset {
    ($path:literal,$mime:literal) => {
        get(|| async {
            (
                [("content-type", $mime)],
                include_bytes!(concat!("../../dist/", $path)).as_slice(),
            )
        })
    };
}
fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let route = UdpSocket::bind("0.0.0.0:0")?;
            let ip = route
                .connect("1.1.1.1:53")
                .and_then(|_| route.local_addr())
                .ok()
                .map(|a| a.ip())
                .filter(|ip| matches!(ip,std::net::IpAddr::V4(v) if v.is_private()))
                .or_else(|| {
                    if_addrs::get_if_addrs()
                        .ok()?
                        .into_iter()
                        .map(|i| i.ip())
                        .find(|ip| matches!(ip,std::net::IpAddr::V4(v) if v.is_private()))
                })
                .unwrap_or(std::net::Ipv4Addr::LOCALHOST.into());
            let directory = app.path().app_local_data_dir()?.join(ip.to_string());
            let listener = TcpListener::bind((ip, 8443)).or_else(|_| TcpListener::bind((ip, 0)))?;
            listener.set_nonblocking(true)?;
            let token = format!("{:032x}", rand::random::<u128>());
            let url = format!("https://{}/#{}", listener.local_addr()?, token);
            let (output, rx) = mpsc::channel::<Output>();
            let audio = Arc::new(Mutex::new(audio::Buffer::default()));
            let buffer = audio.clone();
            std::thread::spawn(move || {
                let mut stream = None;
                while let Ok((name, reply)) = rx.recv() {
                    drop(stream.take());
                    if name == "\0" {
                        continue;
                    }
                    let _ = reply.send(audio::start(&name, buffer.clone()).map(|(s, r)| {
                        stream = Some(s);
                        r
                    }));
                }
            });
            let config = tauri::async_runtime::block_on(tls::setup(&directory, &ip.to_string()))?;
            let state = Arc::new(Receiver {
                url,
                token,
                directory,
                audio,
                output,
                session: Mutex::default(),
                generation: watch::channel(0).0,
            });
            app.manage(state.clone());
            let router = Router::new()
                .route(
                    "/",
                    get(|| async { Html(include_str!("../../dist/index.html")) }),
                )
                .route("/app.js", asset!("app.js", "text/javascript"))
                .route("/style.css", asset!("style.css", "text/css"))
                .route("/capture.js", asset!("capture.js", "text/javascript"))
                .route("/icon.png", asset!("icon.png", "image/png"))
                .route("/speex.js", asset!("speex.js", "text/javascript"))
                .route("/speex.wasm", asset!("speex.wasm", "application/wasm"))
                .route("/audio", get(socket))
                .with_state(state);
            tauri::async_runtime::spawn(async move {
                axum_server::from_tcp_rustls(listener, config)
                    .unwrap()
                    .serve(router.into_make_service())
                    .await
                    .expect("HTTPS");
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            status,
            disconnect,
            choose,
            export_cert,
            audio::devices
        ])
        .run(tauri::generate_context!())
        .expect("Micdrop");
}
