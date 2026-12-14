# Parameterized Skid Buffer (`skid_buffer`)

A lightweight, synthesizable SystemVerilog valid/ready pipeline register slice (`skid_buffer`) with independently configurable forward (`valid`/`data`) and backward (`ready`) register stages. Designed for high-frequency ASIC and FPGA datapaths, it achieves **100% throughput (1 beat/cycle)** with **zero bubbles** across all parameter combinations.

---

## Features

- **Independent pipeline control:** Enable or bypass forward (`FWD_REG`) and backward (`BWD_REG`) register stages via parameters.
- **Full timing isolation:** In full mode (`FWD_REG = 1`, `BWD_REG = 1`), all output ports are isolated from upstream/downstream combinational paths—`m_valid` and `m_data` drive directly from flip-flop Q pins, and `s_ready` drives from `!skid_valid` (single inverter or QN pin).
- **100% throughput, zero bubbles:** Sustains back-to-back transfers and recovers immediately from downstream stalls without inserting idle cycles.
- **Modular hierarchy:** Built from reusable standalone `bwd_pipe` and `fwd_pipe` submodules conditionally instantiated at the top level.
- **AXI-Stream compliant:** Preserves valid/ready stability rules (`m_data` and `m_valid` remain constant while `m_valid && !m_ready`; no combinational `valid`-to-`ready` loops).
- **Power-aware datapath:** Data registers (`skid_data`, `out_data`) are clock-enabled only on active captures/transfers, preventing unnecessary toggling during idle cycles.

---

## Microarchitecture

The top-level `skid_buffer` cascades the **backward stage (`bwd_pipe`)** ahead of the **forward stage (`fwd_pipe`)** over an internal `mid_*` valid/ready interface:

![skid_buffer Microarchitecture](https://github.com/jomonkjoy/skid_buffer/blob/main/doc/skid_buffer_uarch.png)

### Stage Logic Equations (`BWD_REG = 1`, `FWD_REG = 1`)

| Stage | Signal / Register | Equation / Condition |
| :--- | :--- | :--- |
| **`bwd_pipe`** | `s_ready` | `!skid_valid` |
| **`bwd_pipe`** | `mid_valid` | `skid_valid \|\| s_valid` |
| **`bwd_pipe`** | `mid_data` | `skid_valid ? skid_data : s_data` |
| **`bwd_pipe`** | `skid_valid` (next) | `0` when `mid_ready`; `1` when `!mid_ready && s_valid && !skid_valid`; else hold |
| **`bwd_pipe`** | `skid_data` (EN) | `!mid_ready && s_valid && !skid_valid` (loads `s_data`) |
| **`fwd_pipe`** | `mid_ready` | `!out_valid \|\| m_ready` |
| **`fwd_pipe`** | `m_valid` / `m_data` | `out_valid` / `out_data` |
| **`fwd_pipe`** | `out_valid` (EN) | `mid_ready` (loads `mid_valid`) |
| **`fwd_pipe`** | `out_data` (EN) | `mid_ready && mid_valid` (loads `mid_data`) |

### Why Backward-Before-Forward?

Placing `bwd_pipe` upstream of `fwd_pipe` guarantees optimal port timing in full mode (`BWD_REG = 1`, `FWD_REG = 1`):

- `s_ready` comes directly from `!skid_valid` (single inverter from flip-flop Q).
- `m_valid` and `m_data` come directly from `out_valid` and `out_data` (flip-flop Q pins).
- All combinational steering logic (the 2:1 `mid_data` mux and the `mid_valid`/`mid_ready` OR gates) stays strictly internal between the two register stages.

Reversing the order (`fwd_pipe` before `bwd_pipe`) would expose the 2:1 data mux on `m_data` and OR gates on both `m_valid` and `s_ready`.

---

## Repository Structure

```text
.
├── docs/
│   └── skid_buffer_uarch.png   # Microarchitecture block diagram
├── rtl/
│   ├── bwd_pipe.sv             # Backward (skid) register stage
│   ├── fwd_pipe.sv             # Forward (output) register stage
│   └── skid_buffer.sv          # Parameterized top-level wrapper
└── README.md
```

---

## Parameters

| Parameter | Type | Default | Description |
| :--- | :--- | :---: | :--- |
| `DATA_WIDTH` | `int` | `32` | Width of `s_data` and `m_data` payload buses in bits. |
| `FWD_REG` | `bit` | `1'b1` | `1`: Instantiate `fwd_pipe` to register `m_valid` and `m_data`. `0`: Wire bypass. |
| `BWD_REG` | `bit` | `1'b1` | `1`: Instantiate `bwd_pipe` to register `s_ready` via a skid register. `0`: Wire bypass. |

---

## Operating Modes

| `FWD_REG` | `BWD_REG` | Mode | Storage | Forward Latency | Backward Latency | Throughput | Combinational Feedthrough |
| :---: | :---: | :--- | :---: | :---: | :---: | :---: | :--- |
| `0` | `0` | **Bypass** | 0 regs | 0 cycles | 0 cycles | 100% | `valid`, `data`, `ready` |
| `1` | `0` | **Forward Slice** | 1 reg | 1 cycle | 0 cycles | 100% | `m_ready` -> `s_ready` (OR gate) |
| `0` | `1` | **Backward (Half-Skid) Slice** | 1 reg | 0 cycles | 1 cycle | 100% | `s_valid`/`s_data` -> `m_valid`/`m_data` (OR / 2:1 mux) |
| `1` | `1` | **Full Skid Buffer** | 2 regs | 1 cycle | 1 cycle | 100% | None |

---

## Port Interface

| Port | Direction | Width | Reset Value | Description |
| :--- | :---: | :---: | :---: | :--- |
| `clk` | Input | 1 | — | Rising-edge system clock. |
| `rst_n` | Input | 1 | — | Asynchronous active-low reset. |
| `s_valid` | Input | 1 | — | Upstream data valid qualifier. |
| `s_ready` | Output | 1 | `1'b1`* | Upstream ready / backpressure signal. |
| `s_data` | Input | `DATA_WIDTH` | — | Upstream payload data. |
| `m_valid` | Output | 1 | `1'b0`† | Downstream data valid qualifier. |
| `m_ready` | Input | 1 | — | Downstream ready / backpressure signal. |
| `m_data` | Output | `DATA_WIDTH` | `'0`† | Downstream payload data. |

*\*`s_ready` during reset: `1'b1` when `BWD_REG = 1` (`!skid_valid`) or `FWD_REG = 1` (`!out_valid || m_ready`); combinational pass-through of `m_ready` in `0/0` bypass mode.*  
*†`m_valid` / `m_data` during reset: `1'b0` / `'0` when `FWD_REG = 1`; combinational pass-through of `s_valid` / `s_data` when `FWD_REG = 0` (since `skid_valid = 0` in reset).*

---

## Handshake & Stall Behavior

In full skid mode (`FWD_REG = 1`, `BWD_REG = 1`), the buffer operates across three reachable states (state `out_valid = 0, skid_valid = 1` is unreachable because `out_valid = 0` forces `mid_ready = 1`, which clears `skid_valid`):

| State | `out_valid` | `skid_valid` | `m_valid` | `s_ready` | Operation |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **Empty** | `0` | `0` | `0` | `1` | Incoming beat loads directly into `out_data`. |
| **Busy** | `1` | `0` | `1` | `1` | Streams 1 beat/cycle when `m_ready = 1`; captures incoming beat into `skid_data` if `m_ready = 0 && s_valid = 1`. |
| **Full** | `1` | `1` | `1` | `0` | Stalls upstream; drains `skid_data` into `out_data` on the cycle `m_ready = 1` and reasserts `s_ready = 1` on the next cycle. |

### Stall-and-Resume Trace (`FWD_REG = 1`, `BWD_REG = 1`)

Continuous upstream input (`s_valid = 1`) with a 2-cycle downstream stall on cycles 1–2:

| Cycle | `m_ready` | `s_ready` | `skid_data` | `out_data` (`m_data`) | Accepted In | Emitted Out |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 0 | `1` | `1` | — | `D0` | `D1` -> `out` | `D0` |
| 1 | `0` | `1` | — | `D1` | `D2` -> `skid` | *(stalled)* |
| 2 | `0` | `0` | `D2` | `D1` | *(backpressured)* | *(stalled)* |
| 3 | `1` | `0` | `D2` | `D1` | *(backpressured)* | `D1` (`D2` -> `out`) |
| 4 | `1` | `1` | — | `D2` | `D3` -> `out` | `D2` |
| 5 | `1` | `1` | — | `D3` | `D4` -> `out` | `D3` |

### Protocol Requirements

- Upstream must hold `s_valid` asserted and `s_data` stable on every cycle where `s_valid && !s_ready`.
- `m_valid` does not depend combinationally on `m_ready`, and `s_ready` does not depend combinationally on `s_valid` in any parameter configuration.

---

## Instantiation Example

```systemverilog
skid_buffer #(
    .DATA_WIDTH (64),
    .FWD_REG    (1'b1),
    .BWD_REG    (1'b1)
) u_skid_buffer (
    .clk     (clk),
    .rst_n   (rst_n),

    .s_valid (up_valid),
    .s_ready (up_ready),
    .s_data  (up_data),

    .m_valid (dn_valid),
    .m_ready (dn_ready),
    .m_data  (dn_data)
);
```

---

## Physical Design, Synthesis & Lint Notes

- **Reset fanout optimization:** `skid_data` and `out_data` are qualified by `skid_valid` and `out_valid`. For wide datapaths (e.g., 256–1024 bits), removing `skid_data <= '0` and `out_data <= '0` from the reset branch reduces reset tree fanout and cell area without affecting functional correctness.
- **Reset value of `s_ready`:** Driving `s_ready` high during reset is AXI-Stream compliant (`TREADY` is don't-care while `ARESETn` is low) and allows acceptance on the first active cycle after reset release. If upstream logic requires `s_ready == 0` during reset, register `s_ready` explicitly with a reset value of `1'b0`.
- **Bypass-mode lint cleanliness:** When `FWD_REG = 0` and `BWD_REG = 0`, `clk` and `rst_n` are unused. Add an unused-signal sink (e.g., `logic unused_ok = &{1'b0, clk, rst_n};`) inside the bypass branch if your linter flags unreferenced ports.
- **Hierarchical STA:** In `1/1` mode, preserving `u_bwd_pipe` and `u_fwd_pipe` hierarchy keeps only single-stage combinational logic on the internal `mid_*` signals while leaving all external boundary ports registered.
