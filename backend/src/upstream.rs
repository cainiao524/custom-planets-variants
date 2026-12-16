//! Resolve an optional HTTP route only on startup or explicit user request.
use anyhow::{Context, Result, ensure};
use serde_json::Value;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::time::Duration;

const COMMON_PORTS: [u16; 4] = [7890, 7897, 10809, 10808];

fn local_address(input: &str) -> Result<SocketAddr> {
    let invalid = "请输入本机 HTTP 地址及端口 / Enter a loopback HTTP address and port";
    let input = input.trim();
    let authority = input.strip_prefix("http://").unwrap_or(input);
    let authority = authority.strip_suffix('/').unwrap_or(authority);
    let normalized;
    let address = if let Some(port) = authority.strip_prefix("localhost:") {
        normalized = format!("127.0.0.1:{port}");
        &normalized
    } else if authority.bytes().all(|b| b.is_ascii_digit()) {
        normalized = format!("127.0.0.1:{authority}");
        &normalized
    } else {
        authority
    };
    let socket: SocketAddr = address.parse().context(invalid)?;
    ensure!(socket.ip().is_loopback() && socket.port() > 0, invalid);
    Ok(socket)
}

pub fn validate(settings: &Value) -> Result<()> {
    if let Some(mode) = settings.get("upstreamMode") {
        ensure!(
            matches!(mode.as_str(), Some("system" | "auto" | "manual")),
            "Invalid upstream mode"
        );
    }
    if let Some(address) = settings.get("upstreamAddress") {
        local_address(address.as_str().context("Invalid HTTP address")?)?;
    }
    ensure!(
        settings["upstreamMode"] != "manual" || settings["upstreamAddress"].is_string(),
        "请填写本机 HTTP 地址 / Enter a local HTTP address"
    );
    Ok(())
}

// An open port alone could be any local service. Verify CONNECT to a short-lived
// local listener. There is no external test destination, DNS lookup or TLS.
fn probe(candidate: SocketAddr) -> std::io::Result<bool> {
    let timeout = Duration::from_millis(200);
    let mut stream = TcpStream::connect_timeout(&candidate, timeout)?;
    stream.set_read_timeout(Some(timeout))?;
    stream.set_write_timeout(Some(timeout))?;
    let listener = TcpListener::bind(("127.0.0.1", 0))?;
    listener.set_nonblocking(true)?;
    let address = listener.local_addr()?;
    write!(
        stream,
        "CONNECT {address} HTTP/1.1\r\nHost: {address}\r\n\r\n"
    )?;
    let mut status = [0; 12];
    stream.read_exact(&mut status)?;
    Ok((&status == b"HTTP/1.1 200" || &status == b"HTTP/1.0 200")
        && listener
            .accept()
            .is_ok_and(|(_, peer)| peer.ip().is_loopback()))
}

pub fn resolve(settings: &Value, reserved: u16) -> Result<Option<String>> {
    validate(settings)?;
    if settings["useSystemProxy"] != true {
        return Ok(None);
    }
    match settings["upstreamMode"].as_str() {
        Some("manual") => {
            let addr = local_address(settings["upstreamAddress"].as_str().unwrap())?;
            ensure!(
                addr.port() != reserved,
                "上游代理端口冲突 / Local proxy loop"
            );
            Ok(Some(format!("http://{addr}")))
        }
        Some("auto") => {
            let saved = super::platform::system_upstream(true)
                .ok()
                .flatten()
                .and_then(|value| local_address(&value).ok());
            let common = COMMON_PORTS.map(|port| SocketAddr::from(([127, 0, 0, 1], port)));
            let candidates = saved
                .into_iter()
                .chain(common.into_iter().filter(|a| Some(*a) != saved));
            for candidate in candidates {
                if candidate.port() != reserved && probe(candidate).unwrap_or(false) {
                    return Ok(Some(format!("http://{candidate}")));
                }
            }
            Ok(None)
        }
        _ => {
            let route = super::platform::system_upstream(false)?;
            if let Some(value) = &route {
                ensure!(
                    !value
                        .rsplit_once(':')
                        .is_some_and(|(_, port)| port.parse::<u16>().ok() == Some(reserved)),
                    "上游代理端口冲突 / Local proxy loop"
                );
            }
            Ok(route)
        }
    }
}

pub fn playfab(route: Option<&str>) -> Option<SocketAddr> {
    route.and_then(|address| local_address(address).ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn explicit_loopback_only() {
        for address in ["7890", "http://localhost:7890", "127.0.0.1:7890/"] {
            let settings =
                json!({"useSystemProxy":true,"upstreamMode":"manual","upstreamAddress":address});
            assert_eq!(
                resolve(&settings, 7000).unwrap().as_deref(),
                Some("http://127.0.0.1:7890")
            );
            assert!(resolve(&settings, 7890).is_err());
        }
        assert_eq!(playfab(Some("http://[::1]:9000")).unwrap().port(), 9000);
        for bad in [
            "",
            "http://example.com:80",
            "http://127.0.0.1:0",
            "https://localhost:7890",
            "user@127.0.0.1:80",
            "127.0.0.1:7890/path",
            "0.0.0.0:80",
            "127.0.0.1:65536",
        ] {
            assert!(local_address(bad).is_err());
        }
        assert!(
            resolve(&json!({"useSystemProxy":false,"upstreamMode":"auto"}), 0)
                .unwrap()
                .is_none()
        );
        assert!(validate(&json!({"upstreamMode":"manual"})).is_err());
        assert!(validate(&json!({"upstreamMode":"unknown"})).is_err());
    }
}
