//! A stand-in for uniswap_backend, for uniswap_ui's `nix run .#ui-tests-swaps`: the same
//! contract (src/glue.rs), one network and one account, and swaps that end as the test asks.

#[cfg(feature = "logos_module")]
mod glue;
