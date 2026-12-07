//! uniswap_backend's contract, as logos-uniswap-backend's src/glue.rs declares it, with no chain
//! behind it. A swap waits for approval and ends as its request's `fake` object says:
//! `{ buildMs?, settleAfterPolls?, cancel?: "take" | "refuse" }` — built after `buildMs`,
//! broadcast on the `settleAfterPolls`th `swap_status`, and `cancel_swap` taken or refused as
//! when the broadcast is already claimed.

use std::collections::HashMap;
use std::time::Duration;

use serde_json::{json, Value};

pub trait UniswapBackendModule: Send + Sync + 'static {
    fn networks(&self) -> String;
    fn verdict(&self, chain_id: i64) -> String;
    fn tokens(&self, chain_id: i64) -> String;
    fn catalogue(&self, chain_id: i64, query: String, offset: i64, limit: i64) -> String;
    fn balances(&self, chain_id: i64, address: String, tokens_json: String) -> String;
    fn fee_tiers(&self, chain_id: i64) -> String;
    fn accounts(&self) -> String;
    fn quote(&self, request_json: String) -> String;
    fn swap(&self, request_json: String) -> String;
    fn swap_status(&self, request_id: String) -> String;
    fn cancel_swap(&self, request_id: String) -> String;
    fn swaps(&self, address: String, chain_id: i64) -> String;
    fn on_context_ready(&self, _ctx: &RustModuleContext) {}
}

pub trait UniswapBackendModuleEvents {
    fn networks_changed(&self, chain_id: i64);
    fn tokens_changed(&self, chain_id: i64);
    fn accounts_changed(&self, count: i64);
    fn swap_status_changed(&self, request_id: String);
    fn swaps_changed(&self, address: String);
}

// Brings in std::sync::Mutex too.
include!(concat!(env!("CARGO_MANIFEST_DIR"), "/generated/provider_gen.rs"));

const CHAIN: i64 = 11155111;
const ACCOUNT: &str = "0x5A0b54D5dc17e0AadC383d2db43B0a0D3E029c4c";

struct Swap {
    polls: u64,
    settle_after: Option<u64>,
    refuse_cancel: bool,
    cancelled: bool,
}

#[derive(Default)]
struct UniswapBackendImpl {
    swaps: Mutex<HashMap<String, Swap>>,
    next: Mutex<u64>,
}

fn native(chain_id: i64) -> Value {
    json!({ "chainId": chain_id, "symbol": "ETH", "name": "Ether", "decimals": 18, "native": true })
}

impl UniswapBackendModule for UniswapBackendImpl {
    fn networks(&self) -> String {
        json!({ "ok": true, "scope": "testnet",
                "networks": [{ "chainId": CHAIN, "name": "Sepolia", "nativeSymbol": "ETH",
                               "nativeDecimals": 18, "testnet": true, "verifiedProxyMode": "off" }],
                "unsupported": [] })
        .to_string()
    }

    fn verdict(&self, chain_id: i64) -> String {
        json!({ "ok": true, "chainId": chain_id, "mode": "off", "state": "off", "usable": true,
                "blocking": false, "message": "", "action": "", "detail": "" })
        .to_string()
    }

    fn tokens(&self, chain_id: i64) -> String {
        json!({ "ok": true, "chainId": chain_id, "tokens": [native(chain_id)] }).to_string()
    }

    fn catalogue(&self, chain_id: i64, _query: String, _offset: i64, _limit: i64) -> String {
        json!({ "ok": true, "chainId": chain_id, "total": 1, "offset": 0, "shown": 1, "hasMore": false,
                "listed": 0, "tokens": [native(chain_id)] })
        .to_string()
    }

    fn balances(&self, chain_id: i64, address: String, _tokens_json: String) -> String {
        json!({ "ok": true, "chainId": chain_id, "address": address, "tokenSort": "value",
                "balances": [], "route": "rpc" })
        .to_string()
    }

    fn fee_tiers(&self, chain_id: i64) -> String {
        json!({ "ok": false, "chainId": chain_id, "error": "the stand-in has no fee tiers" }).to_string()
    }

    fn accounts(&self) -> String {
        // Counted by tests/swaps.mjs: a read of the accounts after an unlock.
        eprintln!("uniswap_backend (stand-in): accounts read");
        json!({ "ok": true, "accounts": [ACCOUNT] }).to_string()
    }

    fn quote(&self, _request_json: String) -> String {
        json!({ "ok": false, "error": "the stand-in prices nothing" }).to_string()
    }

    fn swap(&self, request_json: String) -> String {
        let req: Value = serde_json::from_str(&request_json).unwrap_or(Value::Null);
        let fake = req.get("fake").cloned().unwrap_or(Value::Null);
        if let Some(ms) = fake.get("buildMs").and_then(Value::as_u64) {
            std::thread::sleep(Duration::from_millis(ms));
        }
        let n = {
            let mut next = self.next.lock().unwrap();
            *next += 1;
            *next
        };
        let id = format!("standin_swap_{n}");
        let handle = format!("standin_approval_{n}");
        self.swaps.lock().unwrap().insert(id.clone(), Swap {
            polls: 0,
            settle_after: fake.get("settleAfterPolls").and_then(Value::as_u64),
            refuse_cancel: fake.get("cancel").and_then(Value::as_str) == Some("refuse"),
            cancelled: false,
        });
        eprintln!("uniswap_backend (stand-in): swap {id} awaits approval {handle}");
        json!({ "ok": true, "pending": true, "requestId": id, "handle": handle,
                "chainId": req.get("chainId").cloned().unwrap_or(json!(CHAIN)), "from": ACCOUNT,
                "purpose": "Swap on the stand-in", "amountOutMin": "0", "deadline": 0 })
        .to_string()
    }

    fn swap_status(&self, request_id: String) -> String {
        let mut swaps = self.swaps.lock().unwrap();
        let Some(s) = swaps.get_mut(&request_id) else {
            return json!({ "ok": false, "final": true, "error": "no such swap" }).to_string();
        };
        if s.cancelled {
            return json!({ "ok": true, "requestId": request_id, "status": "cancelled", "final": true }).to_string();
        }
        s.polls += 1;
        if s.settle_after.is_some_and(|n| s.polls >= n) {
            let hash = format!("0x{:0>64}", s.polls);
            return json!({ "ok": true, "requestId": request_id, "status": "broadcast", "final": true,
                           "hash": hash, "hashes": [hash] })
            .to_string();
        }
        json!({ "ok": true, "requestId": request_id, "status": "awaitingApproval", "final": false }).to_string()
    }

    fn cancel_swap(&self, request_id: String) -> String {
        let reply = {
            let mut swaps = self.swaps.lock().unwrap();
            match swaps.get_mut(&request_id) {
                None => json!({ "ok": false, "error": "no such swap" }),
                Some(s) if s.refuse_cancel => json!({ "ok": false, "error": "the broadcast is already claimed" }),
                Some(s) => {
                    s.cancelled = true;
                    json!({ "ok": true, "requestId": request_id, "status": "cancelled", "final": true })
                }
            }
        };
        eprintln!("uniswap_backend (stand-in): cancel_swap {request_id}: {reply}");
        if reply["ok"] == json!(true) {
            emit_swap_status_changed(&request_id);
        }
        reply.to_string()
    }

    fn swaps(&self, address: String, chain_id: i64) -> String {
        json!({ "ok": true, "chainId": chain_id, "address": address, "stillDue": false, "swaps": [] }).to_string()
    }
}

#[no_mangle]
pub extern "Rust" fn logos_module_install() {
    install::<UniswapBackendImpl>();
}
