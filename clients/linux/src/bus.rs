//! Blocking D-Bus calls over zbus (Linux only). zbus has only an async API
//! since version 6; this client has no async runtime, so each call here runs
//! one future to its end with `zbus::block_on`. Between calls a helper thread
//! of zbus keeps the connection going.
//!
//! Never call these from inside an async block: a nested `block_on` panics.

use std::future::poll_fn;
use std::pin::Pin;
use std::time::Duration;

use futures_core::Stream;
use zbus::message::Message;
use zbus::proxy::{CacheProperties, SignalStream};
use zbus::{Connection, DynamicType, Proxy, block_on, connection};

/// A bus connection. Clones share it.
#[derive(Clone)]
pub struct Bus(Connection);

impl Bus {
    /// The session bus, where a call fails after `timeout`, if one is given.
    pub fn session(timeout: Option<Duration>) -> zbus::Result<Bus> {
        Bus::build(connection::Builder::session(), timeout)
    }

    /// The bus at a D-Bus address, where a call fails after `timeout`.
    pub fn address(address: &str, timeout: Duration) -> zbus::Result<Bus> {
        Bus::build(connection::Builder::address(address), Some(timeout))
    }

    fn build(builder: connection::Builder<'_>, timeout: Option<Duration>) -> zbus::Result<Bus> {
        let builder = match timeout {
            Some(t) => builder.method_timeout(t),
            None => builder,
        };
        block_on(builder.build()).map(Bus)
    }

    /// This connection's name on the bus (`:1.42`).
    pub fn unique_name(&self) -> Option<String> {
        self.0.unique_name().map(|n| n.to_string())
    }

    /// Call a method and wait for its reply.
    pub fn call<B>(&self, dest: &str, path: &str, iface: &str, method: &str, body: &B) -> zbus::Result<Message>
    where
        B: serde::Serialize + DynamicType,
    {
        block_on(self.0.call_method(Some(dest), path, Some(iface), method, body))
    }

    /// Subscribe to a signal; those sent after this returns are not missed.
    pub fn signals(&self, dest: &str, path: &str, iface: &str, signal: &'static str) -> zbus::Result<Signals> {
        block_on(async {
            let proxy: Proxy<'_> = zbus::proxy::Builder::new(&self.0)
                .destination(dest)
                .path(path)
                .interface(iface)
                .cache_properties(CacheProperties::No)
                .build()
                .await?;
            proxy.receive_signal(signal).await.map(Signals)
        })
    }
}

/// The signals of one subscription. `next` blocks until one arrives, and
/// gives None once the connection is closed.
pub struct Signals(SignalStream<'static>);

impl Iterator for Signals {
    type Item = Message;

    fn next(&mut self) -> Option<Message> {
        block_on(poll_fn(|cx| Pin::new(&mut self.0).poll_next(cx)))
    }
}
