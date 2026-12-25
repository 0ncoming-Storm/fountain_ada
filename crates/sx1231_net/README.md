# sx1231_net

Hardware-agnostic, SPARK-proved acknowledged-transfer link layer for packet
radios. It runs over any radio that implements the abstract `Link_Radio`
interface; the companion adapter binds it to the `sx1231` driver.

The crate has four layers, all `SPARK_Mode (On)` except the small adapter
glue described below:

- **`SX1231_Net`**: the polled link engine. One acknowledged send may be in
  flight at a time. `Service` advances timers, drains incoming frames, handles
  ACKs and retransmits, and returns one event. It never blocks and never calls
  a delay.
- **`SX1231_Net.Frame_Codec`** (`SPARK_Mode (On)`): pure wire encode/decode
  for the 3-byte header and payload, with exact success postconditions.
- **`SX1231_Net.Dedupe`** (`SPARK_Mode (On)`): per-peer sequence tracking. It
  separates the pure query `Is_Duplicate` (unknown peer = `False`), the table
  update `Record_Peer` (named so because `Record` is an Ada reserved word),
  and `Check_And_Update`, proved to preserve the peer table invariant.
- **`SX1231_Net.SX1231_Link`**: adapter from `Link_Radio` to
  `SX1231_Driver.Radio` over `SX1231_Driver.Radio_Bus`.

## Wire format

A net frame is carried in the radio payload:

| Offset | Field | Meaning |
| --- | --- | --- |
| 1 | `Ctrl` | Bit 7 = kind: `0` DATA, `1` ACK. Bits 6 .. 0 are reserved and must be zero. |
| 2 | `Src` | Sender node address. |
| 3 | `Seq` | Sequence number, wraps modulo 256. |
| 4 .. | Payload | DATA only; up to `Max_Net_Payload = 59` bytes. |

`Header_Size = 3`, `Max_Frame_Size = 62`, `Max_Net_Payload = 59`, and
`Max_Rx_Buffered = 4` are public constants. `Net_Config` carries `Node_Addr`,
`Broadcast_Addr` (default `16#FF#`), `Ack_Window_Ms` (1 .. 1000, default 30),
`Max_Attempts` (1 .. 10, default 3), and `Retry_Gap_Ms` (0 .. 100, default 5).
`Node_Addr` and `Broadcast_Addr` must differ; `Configure` has that
precondition. `Decode_Frame` rejects an ACK frame that carries payload bytes:
only a 3-byte ACK header is accepted.

## Sender policy

- `Start_Send (L, Dest, Payload, St)` accepts at most one outstanding send.
  It returns `Err_Radio_Fault` while the link is faulted, `Err_Busy` while a
  send is in flight, and `Err_Too_Long` when the payload exceeds
  `Max_Net_Payload`; otherwise it returns `Submitted`.
- `Service` sends DATA through `Link_Radio.Send_Frame`. `Tx_Sent` and
  `Tx_Error` count as attempts and start the ACK window. `Tx_Channel_Busy`
  counts as an attempt and a busy attempt, then schedules a retry after
  `Retry_Gap_Ms` unless `Max_Attempts` is reached. `Tx_Fault` faults the link.
- An ACK matches only when `Dest = Node_Addr`, the link is waiting for an ACK
  or in a retry gap, at least one attempt has been made, `Src = Tx_Dest`, and
  `Seq = Tx_Seq`. A matching ACK makes `Send_Result = Delivered`.
- The ACK window and retry gap use `Now_Ms` from the radio. When the window
  expires without an ACK, the link retries until `Max_Attempts`.
- Final status is `Channel_Busy` when every attempt was busy, `No_Ack` when
  attempts were sent or mixed with busy results and no ACK arrived, and
  `Err_Radio` after a radio fault. `Reinitialize` clears the fault, aborts any
  pending send, resets `Send_Result` to `Pending`, and preserves the sequence
  counter, dedupe history, and any unread received payload.

## Receiver policy

- `Service` drains up to `Max_Drain_Per_Service = 8` incoming frames per call,
  stopping early on an empty receive, a fault, or the first new DATA payload.
  A frame is accepted only when `Recv_Frame` returns `Rx_Frame` and the codec
  accepts the header; malformed frames are ignored. `Recv_Frame` also returns
  `Rssi_dBm : out Integer`, the dBm estimate for that frame; `-127` means
  none/unknown and matches the driver's `Last_RSSI` initial value. The
  implementation must set `-127` on `Rx_Empty` and `Rx_Fault`. The value is
  stored in the receive-ring slot with its payload, so a fetched frame keeps
  the RSSI of its own reception even when later frames arrive.
- The receive path holds a 4-slot FIFO ring (`Max_Rx_Buffered = 4`, with
  head, tail, and count state covered by `Link_Invariant`). DATA for
  `Node_Addr` or `Broadcast_Addr` is checked against the dedupe table without
  modifying it (`Is_Duplicate`). New DATA with a free slot is appended, its
  `(Src, Seq)` is recorded, and it is reported as `Data_Received`. New DATA
  when the ring is full is dropped: it is not stored, not acknowledged, and
  its `(Src, Seq)` is not recorded, so a retransmission of that `Seq` is
  accepted once a slot frees. A duplicate is reported as
  `Duplicate_Dropped` and is not stored again.
- A new or duplicate unicast DATA frame is acknowledged by sending an ACK
  frame with `Src = Node_Addr` and the received `Seq` back to the sender.
  Duplicates are re-acknowledged immediately even when the ring is full.
  Broadcast DATA is delivered but never ACKed; a full ring also drops a new
  broadcast without recording dedupe.
- Dedupe is per peer over a 16-sequence window: `Last_Seq - Seq < 16` (mod
  256) is a duplicate. The table holds `Max_Peers = 8` peers; a new peer when
  full evicts the deterministic round-robin slot `Next_Evict`.
- `Get_Received` dequeues the oldest stored frame and returns `Fetched` once
  per stored frame, with the slot's `Rssi_dBm`; or `No_Data` with zeroed
  `Src`/`Payload`/`Len` and `Rssi_dBm = -127` when the ring is empty. Its
  postcondition requires `Rssi_dBm = -127` on `No_Data`.
- Event priority within one `Service` call is `Data_Received`, then
  `Duplicate_Dropped`, then `Send_Completed`, then `Nothing`.

## Error handling

- A radio fault (`Tx_Fault` from DATA or ACK transmission, or `Rx_Fault` from
  receive) puts the link in the faulted state and sets `Send_Result` to
  `Err_Radio`, aborting any send in flight. Further `Start_Send` calls return
  `Err_Radio_Fault`; no radio frames are sent or received until
  `Reinitialize`.
- ACK transmissions go through the same `Link_Radio.Send_Frame` path and can
  return `Tx_Channel_Busy` or `Tx_Error` when LBT or the air is busy. The
  receiver ignores those results rather than queueing a second ACK: the
  sender's retry timer retransmits DATA, the duplicate is detected, and the
  duplicate path sends the ACK again. This keeps the receiver stateless apart
  from the dedupe table and is self-healing without a separate ACK queue.
- `Tx_Channel_Busy` or `Tx_Error` on an ACK does not fault the link. Only
  `Tx_Fault` or `Rx_Fault` does.
- In `SX1231_Link`, `Initialize` returns `Err_SPI_Fault` if no bus was
  attached with `Attach`; `Send_Frame` returns `Tx_Fault` for a fault or an
  `Unknown` radio mode, and `Recv_Frame` returns `Rx_Fault` for a fault, an
  `Unknown` mode, or a radio left in TX mode. After a successful driver
  `Receive`, `Recv_Frame` sets `Rssi_dBm := SX1231_Driver.Last_RSSI_dBm
  (L.Radio)`; otherwise it sets `-127`. `Now_Ms` returns 0 before attachment.

## Usage

Implement `SX1231_Net.Link_Radio` for your packet radio, or use the included
`SX1231_Link.Adapter` with an `SX1231_Driver.Radio_Bus` implementation:

```ada
with SX1231_Codec; use SX1231_Codec;
with SX1231_Net; use SX1231_Net;
with SX1231_Net.SX1231_Link; use SX1231_Net.SX1231_Link;
with SX1231_Driver;

procedure Example is
   Bus     : My_Bus;          --  implements SX1231_Driver.Radio_Bus
   Adp     : Adapter;
   L       : Link;
   St      : SX1231_Driver.Status_Code;
   Sub     : Submit_Status;
   Ev      : Link_Event;
   Src     : U8;
   Data    : Net_Buffer;
   Len     : Net_Length;
   Rssi    : Integer;
   Fetch   : Fetch_Status;
   Payload : constant Byte_Array (1 .. 5) := [1, 2, 3, 4, 5];
begin
   Attach (Adp, Bus);
   Initialize (Adp, (others => <>), St);
   Configure (L, (Node_Addr => 16#01#, others => <>));

   Start_Send (L, 16#02#, Payload, Sub);
   if Sub = Submitted then
      loop
         Service (L, Adp, Ev);
         exit when Send_Result (L) in
           Delivered | No_Ack | Channel_Busy | Err_Radio;
      end loop;
   end if;

   Get_Received (L, Src, Data, Len, Rssi, Fetch);
   if Fetch = Fetched then
      null;  --  Data (1 .. Len) from Src
   end if;
end Example;
```

`Service` is polled from your main loop or scheduler; the link layer has no
tasking or interrupt dependencies. The bus passed to `Attach` must outlive the
adapter, and `Attach` must be called before `Initialize`.

## Interface deviations from the design prompt

These choices were needed to keep the engine SPARK-provable and to match the
`SX1231_Driver` API; the docs and adapter use them consistently:

- `Link_Radio.Send_Frame` takes `Dest : U8` in addition to `Frame` and `St`,
  because the SX1231 radio destination is separate from the net header `Src`.
- `Link_Radio.Recv_Frame` returns `Dest : out U8` so `Service` can filter by
  `Node_Addr` or `Broadcast_Addr`, and `Rssi_dBm : out Integer` so each
  received frame carries its dBm estimate (`-127` = none/unknown).
- `Service` takes `Radio : in out Link_Radio'Class` as a parameter; SPARK
  cannot store an interface object inside the proved `Link` record.
- Radio results are split into `Tx_Result = (Tx_Sent, Tx_Channel_Busy,
  Tx_Error, Tx_Fault)` and `Rx_Result = (Rx_Frame, Rx_Empty, Rx_Fault)`.
- `Net_Config` adds `Node_Addr` and `Broadcast_Addr` with defaults `16#01#`
  and `16#FF#`.
- `Start_Send` takes `Dest` and `Payload` and returns
  `Submit_Status = (Submitted, Err_Busy, Err_Too_Long, Err_Radio_Fault)`.
- `Get_Received` returns `Rssi_dBm` and `Fetch_Status = (Fetched, No_Data)`
  and zeroes the outputs on `No_Data` (including `Rssi_dBm = -127`).

## Adapter proof notes

The adapter exposes the full `Adapter` record and keeps the address-to-bus
pointer conversion in a nested `Conv_Pkg` (`SPARK_Mode => Off`) because GNAT
rejects a private extension of a limited interface and generic instantiations
inside primitive bodies with the early-call-region error `E0003`. For the same
reason the driver-call glue `Glue` is declared `SPARK_Mode (On)` with
`Global => null` contracts and its body is `SPARK_Mode (Off)` at the end of
the package body. `Conv_Pkg` and `Glue` are part of the trusted computing base;
all `SPARK_Mode (On)` adapter subprograms are proved.

## Build, proof, and self-test

From `crates/sx1231_net`:

```sh
alr build
gnatprove -P sx1231_net.gpr -j1 --checks-as-errors=on
gprbuild -P tests/sx1231_net_selftest.gpr
./tests/bin/sx1231_net_selftest
```

If your GNATprove installation does not pick up the path dependency, set
`GPR_PROJECT_PATH="$PWD/../sx1231"` for the proof command. The project uses
GNATprove level 2 and a 30 s timeout.

## Proof status

| Package | SPARK mode | Proved checks | Unproved | Notes |
| --- | --- | --- | --- | --- |
| `SX1231_Net` | On | 102 | 0 | Sender/receiver state machine, 4-slot receive ring invariant, per-slot RSSI, `Outstanding_Sends <= 1`, fault/reinitialize contracts. |
| `SX1231_Net.Frame_Codec` | On | 70 | 0 | Exact encode/decode success characterizations; ACK with payload rejected. |
| `SX1231_Net.Dedupe` | On | 40 | 0 | Peer table invariant, separate query/record operations, duplicate preservation, new-frame recording. |
| `SX1231_Net.SX1231_Link` | On | 31 | 0 | Status mapping, loop bounds, membership in `Link_Radio`, RSSI forwarding. |
| `Conv_Pkg` and `Glue` | Off | 0 | 0 | Documented TCB glue for bus address conversion and driver calls. |
| Crate total | On | 243 | 0 | Sum of the four package rows; the canonical run with the `sx1231` dependency proves 542 checks, 0 unproved. |

Counting method: each row counts every passed check reported per unit (flow
checks plus proof checks); the crate total is the sum of its package rows.

## Out of scope

- Polled master/slave cycle and slot scheduling (the caller drives `Service`).
- RTOS tasks, interrupt handlers, and board-specific bindings.
- Multi-hop routing, retransmission of broadcast DATA, and encryption/AES.
- Fragmentation or reassembly beyond the 59-byte payload limit.
- More than one outstanding acknowledged send, and a receive ring larger
  than `Max_Rx_Buffered = 4` frames.
- A separate ACK queue/retry timer; ACK loss is repaired by DATA retransmit
  and duplicate detection as described above.

## License

MIT. See `LICENSE`.
