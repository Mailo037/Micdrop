#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod access;
mod audio;
mod tls;
mod updates;
mod virtual_mic;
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
    route: Option<(String, String)>,
    url: String,
    access: Mutex<access::Access>,
    directory: PathBuf,
    audio: Arc<Mutex<audio::Buffer>>,
    output: mpsc::Sender<Output>,
    session: Mutex<Session>,
    generation: watch::Sender<u64>,
}
#[derive(Default)]
struct Session {
    connected: bool,
    peer: String,
    muted: bool,
    rate: u32,
    device: String,
}
type Shared = Arc<Receiver>;

#[tauri::command]
fn virtual_route(state: tauri::State<Shared>) -> Option<(String, String)> {
    state.route.clone()
}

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

async fn socket(
    headers: axum::http::HeaderMap,
    ws: WebSocketUpgrade,
    State(state): State<Shared>,
) -> impl IntoResponse {
    if headers.get("origin").and_then(|h| h.to_str().ok()) != Some(state.url.trim_end_matches('/'))
    {
        return axum::http::StatusCode::FORBIDDEN.into_response();
    }
    ws.max_message_size(8192)
        .on_upgrade(move |ws| receive(ws, state))
        .into_response()
}
async fn receive(mut ws: axum::extract::ws::WebSocket, state: Shared) {
    let mut generation = state.generation.subscribe();
    let Ok(Some(Ok(Message::Text(hello)))) =
        tokio::time::timeout(std::time::Duration::from_secs(5), ws.recv()).await
    else {
        return;
    };
    let Some((key, name)) = hello.split_once('|') else {
        return;
    };
    let Some(id) = access::identity(key) else {
        return;
    };
    let decision = state.access.lock().unwrap().request(&id, name);
    if decision == "pending" {
        if ws
            .send(Message::Text(format!("pending:{}", &id[..6]).into()))
            .await
            .is_err()
        {
            return;
        }
        loop {
            tokio::select! {
                _=tokio::time::sleep(std::time::Duration::from_millis(250))=>{},
                _=ws.recv()=>return,
            }
            if !state.access.lock().unwrap().waiting(&id) {
                break;
            }
        }
    }
    let choice = {
        let access = state.access.lock().unwrap();
        let mut session = state.session.lock().unwrap();
        if decision == "busy" || session.connected {
            Err("busy")
        } else if !access.allowed(&id) {
            Err("denied")
        } else {
            session.connected = true;
            session.peer = id;
            Ok(session.device.clone())
        }
    };
    let device = match choice {
        Ok(name) => name,
        Err(reason) => {
            let _ = ws.send(Message::Text(reason.into())).await;
            return;
        }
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
    session.peer.clear();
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
    #[cfg(target_os = "linux")]
    let mut modules = virtual_mic::Modules::create();
    #[cfg(target_os = "linux")]
    let route = modules
        .as_ref()
        .map(|_| ("pulse".to_owned(), "Micdrop".to_owned()));
    #[cfg(windows)]
    let route = virtual_mic::detect();
    #[cfg(not(any(windows, target_os = "linux")))]
    let route: Option<(String, String)> = None;
    tauri::Builder::default()
        .setup(move |app| {
            let probe = UdpSocket::bind("0.0.0.0:0")?;
            let ip = probe
                .connect("1.1.1.1:53")
                .and_then(|_| probe.local_addr())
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
            let listener =
                TcpListener::bind((ip, 8443)).or_else(|_| TcpListener::bind((ip, 8444)))?;
            listener.set_nonblocking(true)?;
            let url = format!("https://{}/", listener.local_addr()?);
            let access =
                access::Access::load(app.path().app_local_data_dir()?.join("devices.json"))?;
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
                access: Mutex::new(access),
                directory,
                audio,
                output,
                session: Mutex::new(Session {
                    device: route.as_ref().map(|r| r.0.clone()).unwrap_or_default(),
                    ..Default::default()
                }),
                route,
                generation: watch::channel(0).0,
            });
            app.manage(state.clone());
            let router = Router::new()
                .route(
                    "/",
                    get(|| async {
                        (
                            [
                                (
                                    "content-security-policy",
                                    "frame-ancestors 'none'; base-uri 'none'",
                                ),
                                ("cache-control", "no-store"),
                            ],
                            Html(include_str!("../../dist/index.html")),
                        )
                    }),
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
            access::permissions,
            access::permit,
            updates::check_update,
            updates::install_update,
            virtual_route,
            status,
            disconnect,
            choose,
            export_cert,
            audio::devices
        ])
        .build(tauri::generate_context!())
        .expect("Micdrop")
        .run(move |_, event| {
            #[cfg(target_os = "linux")]
            if matches!(event, tauri::RunEvent::Exit) {
                drop(modules.take());
            }
            #[cfg(not(target_os = "linux"))]
            let _ = event;
        });
}
