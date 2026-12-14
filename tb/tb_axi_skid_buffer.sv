module tb_axi_skid_buffer;

    localparam int DATA_WIDTH     = 32;
    localparam int STALL_LENS [4] = '{1, 2, 3, 5};

    logic       clk;
    logic [3:0] mode_done;
    logic [3:0] mode_passed;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Dump tb_axi_skid_buffer.vcd by default so `make run && make wave` works directly.
    // Pass +notrace at runtime to disable VCD generation during long runs.
    initial begin
        if (!$test$plusargs("notrace")) begin
            $dumpfile("tb_axi_skid_buffer.vcd");
            $dumpvars(0, tb_axi_skid_buffer);
        end
    end

    // =========================================================================
    // Instantiate and stress all 4 (FWD_REG, BWD_REG) modes in parallel
    //   m=0: FWD=0, BWD=0 (Bypass)
    //   m=1: FWD=0, BWD=1 (Backward / Half-Skid)
    //   m=2: FWD=1, BWD=0 (Forward Slice)
    //   m=3: FWD=1, BWD=1 (Full Skid Buffer)
    // =========================================================================
    for (genvar m = 0; m < 4; m++) begin : gen_mode
        localparam int    MODE_IDX  = m;
        localparam bit    FWD_REG   = MODE_IDX[1];
        localparam bit    BWD_REG   = MODE_IDX[0];
        localparam string MODE_NAME = (FWD_REG && BWD_REG) ? "FWD1_BWD1" :
                                      (FWD_REG)            ? "FWD1_BWD0" :
                                      (BWD_REG)            ? "FWD0_BWD1" :
                                                             "FWD0_BWD0";

        logic                  rst_n;
        logic                  s_valid;
        logic                  s_ready;
        logic [DATA_WIDTH-1:0] s_data;
        logic                  m_valid;
        logic                  m_ready;
        logic [DATA_WIDTH-1:0] m_data;

        // Pre-edge synchronous snapshots (race-free under Verilator --timing)
        logic                  mon_can_advance;
        logic                  mon_m_valid;
        logic                  mon_m_ready;
        logic                  mon_out_fire;

        int unsigned sb_err_cnt     = 0;
        int unsigned stim_err_cnt   = 0;
        int unsigned tx_cnt         = 0;
        int unsigned rx_cnt         = 0;
        int unsigned reset_drop_cnt = 0;

        logic [DATA_WIDTH-1:0] exp_q [$];

        // ---------------------------------------------------------------------
        // DUT instantiation
        // ---------------------------------------------------------------------
        axi_skid_buffer #(
            .DATA_WIDTH (DATA_WIDTH),
            .FWD_REG    (FWD_REG),
            .BWD_REG    (BWD_REG)
        ) u_dut (
            .clk     (clk),
            .rst_n   (rst_n),
            .s_valid (s_valid),
            .s_ready (s_ready),
            .s_data  (s_data),
            .m_valid (m_valid),
            .m_ready (m_ready),
            .m_data  (m_data)
        );

        // ---------------------------------------------------------------------
        // Boundary protocol assertions (valid/ready stability & reset state)
        // ---------------------------------------------------------------------
        a_m_stable: assert property (
            @(posedge clk) disable iff (!rst_n)
            (m_valid && !m_ready) |=> (m_valid && $stable(m_data))
        ) else $error("[%s] Protocol violation: m_valid/m_data unstable while stalled", MODE_NAME);

        a_s_stable: assert property (
            @(posedge clk) disable iff (!rst_n)
            (s_valid && !s_ready) |=> (s_valid && $stable(s_data))
        ) else $error("[%s] TB violation: s_valid/s_data unstable while stalled", MODE_NAME);

        if (FWD_REG) begin : gen_rst_chk_fwd
            a_rst_m_valid: assert property (
                @(posedge clk) !rst_n |-> !m_valid
            ) else $error("[%s] Reset violation: m_valid must be 0 during reset", MODE_NAME);
        end

        if (FWD_REG || BWD_REG) begin : gen_rst_chk_ready
            a_rst_s_ready: assert property (
                @(posedge clk) !rst_n |-> s_ready
            ) else $error("[%s] Reset violation: s_ready must be 1 during reset", MODE_NAME);
        end

        // ---------------------------------------------------------------------
        // Pre-edge handshake monitor (commits alongside DUT flops on posedge)
        // ---------------------------------------------------------------------
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                mon_can_advance <= 1'b1;
                mon_m_valid     <= 1'b0;
                mon_m_ready     <= 1'b0;
                mon_out_fire    <= 1'b0;
            end else begin
                mon_can_advance <= (!s_valid || s_ready);
                mon_m_valid     <= m_valid;
                mon_m_ready     <= m_ready;
                mon_out_fire    <= m_valid && m_ready;
            end
        end

        // ---------------------------------------------------------------------
        // Race-free scoreboard (supports 0-cycle same-edge push+pop)
        // ---------------------------------------------------------------------
        always @(posedge clk) begin
            if (!rst_n) begin
                if (exp_q.size() > 0) begin
                    reset_drop_cnt <= reset_drop_cnt + unsigned'(exp_q.size());
                    exp_q.delete();
                end
            end else begin
                if (s_valid && s_ready) begin
                    exp_q.push_back(s_data);
                    tx_cnt <= tx_cnt + 32'd1;
                end
                if (m_valid && m_ready) begin
                    if (exp_q.size() == 0) begin
                        $error("[%s] Scoreboard underflow: spurious m_valid beat 0x%0h",
                               MODE_NAME, m_data);
                        sb_err_cnt <= sb_err_cnt + 32'd1;
                    end else begin
                        logic [DATA_WIDTH-1:0] exp_val;
                        exp_val = exp_q.pop_front();
                        if (m_data !== exp_val) begin
                            $error("[%s] Data mismatch: exp=0x%0h got=0x%0h (beat %0d)",
                                   MODE_NAME, exp_val, m_data, rx_cnt);
                            sb_err_cnt <= sb_err_cnt + 32'd1;
                        end
                        rx_cnt <= rx_cnt + 32'd1;
                    end
                end
            end
        end

        // ---------------------------------------------------------------------
        // Deterministic PRNG and payload generator
        // ---------------------------------------------------------------------
        int unsigned rng_state;
        int unsigned seq_id;

        function automatic int unsigned next_rand();
            rng_state ^= rng_state << 13;
            rng_state ^= rng_state >> 17;
            rng_state ^= rng_state << 5;
            return rng_state;
        endfunction

        function automatic logic [DATA_WIDTH-1:0] make_payload(input int unsigned id);
            logic [DATA_WIDTH-1:0] val;
            logic [31:0]           word;
            val = '0;
            for (int b = 0; b < DATA_WIDTH; b += 32) begin
                word = ({FWD_REG, BWD_REG, 2'b10, id[27:0]} ^ 32'hA500_5A00) + 32'(b);
                for (int k = 0; (k < 32) && ((b + k) < DATA_WIDTH); k++) begin
                    val[b + k] = word[k];
                end
            end
            return val;
        endfunction

        // Protocol-compliant cycle driver: wait for edge + #1, then drive next cycle
        task automatic drive_cycle(
            input logic want_valid,
            input logic want_ready
        );
            @(posedge clk);
            #1;
            m_ready = want_ready;
            if (mon_can_advance) begin
                s_valid = want_valid;
                if (want_valid) begin
                    s_data = make_payload(seq_id);
                    seq_id = seq_id + 32'd1;
                end
            end
        endtask

        task automatic drain_buffer(input int max_cycles);
            int waited;
            waited = 0;
            while (s_valid || (exp_q.size() > 0)) begin
                drive_cycle(1'b0, 1'b1);
                waited++;
                if (waited > max_cycles) begin
                    $error("[%s] Timeout draining buffer (s_valid=%0b, q_size=%0d)",
                           MODE_NAME, s_valid, exp_q.size());
                    stim_err_cnt = stim_err_cnt + 32'd1;
                    return;
                end
            end
            drive_cycle(1'b0, 1'b1);
        endtask

        task automatic run_random_profile(
            input int unsigned num_cycles,
            input int unsigned valid_pct,
            input int unsigned ready_pct
        );
            logic want_v;
            logic want_r;
            for (int unsigned c = 0; c < num_cycles; c++) begin
                want_v = ((next_rand() % 32'd100) < valid_pct);
                want_r = ((next_rand() % 32'd100) < ready_pct);
                drive_cycle(want_v, want_r);
            end
        endtask

        // ---------------------------------------------------------------------
        // Stimulus sequence
        // ---------------------------------------------------------------------
        initial begin
            mode_done[m]   = 1'b0;
            mode_passed[m] = 1'b0;
            seq_id         = 0;
            rng_state      = 32'h1357_9BDF ^ {28'd0, FWD_REG, BWD_REG, 2'b01};

            rst_n   = 1'b0;
            s_valid = 1'b0;
            s_data  = '0;
            m_ready = 1'b0;

            repeat (4) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            // Phase 1: Continuous 64-beat stream (100% throughput / 0-bubble check)
            drive_cycle(1'b0, 1'b1);
            drive_cycle(1'b0, 1'b1);
            for (int i = 0; i < 64; i++) begin
                drive_cycle(1'b1, 1'b1);
                if ((!FWD_REG && (i >= 1)) || (FWD_REG && (i >= 2))) begin
                    if (!mon_out_fire) begin
                        $error("[%s] Phase 1 throughput bubble at beat %0d", MODE_NAME, i);
                        stim_err_cnt = stim_err_cnt + 32'd1;
                    end
                end
            end
            drive_cycle(1'b0, 1'b1);
            if (!mon_out_fire) begin
                $error("[%s] Phase 1 bubble on final input cycle", MODE_NAME);
                stim_err_cnt = stim_err_cnt + 32'd1;
            end
            if (FWD_REG) begin
                drive_cycle(1'b0, 1'b1);
                if (!mon_out_fire) begin
                    $error("[%s] Phase 1 bubble on final drain cycle", MODE_NAME);
                    stim_err_cnt = stim_err_cnt + 32'd1;
                end
            end
            drain_buffer(16);

            // Phase 2: Directed backpressure stalls (1, 2, 3, 5 cycles) + resume
            for (int idx = 0; idx < 4; idx++) begin
                repeat (4) drive_cycle(1'b1, 1'b1);
                repeat (STALL_LENS[idx]) drive_cycle(1'b1, 1'b0);
                for (int r = 0; r < 8; r++) begin
                    drive_cycle(1'b1, 1'b1);
                    if ((r >= 1) && !mon_out_fire) begin
                        $error("[%s] Phase 2 resume bubble after %0d-cycle stall (r=%0d)",
                               MODE_NAME, STALL_LENS[idx], r);
                        stim_err_cnt = stim_err_cnt + 32'd1;
                    end
                end
                drain_buffer(16);
            end

            // Phase 3: Alternating 50% backpressure
            repeat (4) drive_cycle(1'b1, 1'b1);
            for (int i = 0; i < 64; i++) begin
                drive_cycle(1'b1, i[0]);
                if (mon_m_ready && !mon_m_valid) begin
                    $error("[%s] Phase 3 bubble under alternating ready (i=%0d)", MODE_NAME, i);
                    stim_err_cnt = stim_err_cnt + 32'd1;
                end
            end
            drain_buffer(16);

            // Phase 4: Sparse single-beat bursts into stalled downstream
            for (int i = 0; i < 16; i++) begin
                drive_cycle(1'b1, 1'b0);
                drive_cycle(1'b0, 1'b0);
                drive_cycle(1'b0, 1'b1);
                drive_cycle(1'b0, 1'b1);
            end
            drain_buffer(16);

            // Phase 5: Constrained-random stress (4 traffic profiles)
            run_random_profile(1000, 50, 50); // Balanced
            run_random_profile(1000, 90, 20); // Heavy backpressure
            run_random_profile(1000, 20, 90); // Sparse source
            run_random_profile(1000, 85, 85); // High-rate bursty
            drain_buffer(32);

            // Phase 6: Mid-flight async reset while stalled + recovery
            repeat (4) drive_cycle(1'b1, 1'b0);
            @(negedge clk);
            rst_n   = 1'b0;
            s_valid = 1'b0;
            s_data  = '0;
            m_ready = 1'b0;

            repeat (3) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;

            run_random_profile(256, 75, 75);
            drain_buffer(32);

            // Let final NBA counter updates settle before checking totals
            @(posedge clk);

            if (exp_q.size() != 0) begin
                $error("[%s] Scoreboard non-empty at end (%0d beats left)",
                       MODE_NAME, exp_q.size());
                stim_err_cnt = stim_err_cnt + 32'd1;
            end
            if (tx_cnt != (rx_cnt + reset_drop_cnt)) begin
                $error("[%s] Beat count mismatch: tx=%0d rx=%0d rst_drop=%0d",
                       MODE_NAME, tx_cnt, rx_cnt, reset_drop_cnt);
                stim_err_cnt = stim_err_cnt + 32'd1;
            end

            mode_passed[m] = (sb_err_cnt == 0) && (stim_err_cnt == 0);
            $display("[%s] %s | tx=%0d rx=%0d rst_drop=%0d errors=%0d",
                     MODE_NAME, mode_passed[m] ? "PASS" : "FAIL",
                     tx_cnt, rx_cnt, reset_drop_cnt, sb_err_cnt + stim_err_cnt);
            mode_done[m] = 1'b1;
        end
    end

    // =========================================================================
    // Completion & watchdog
    // =========================================================================
    initial begin
        fork
            begin
                wait (&mode_done);
                if (&mode_passed) begin
                    $display("========================================================");
                    $display("ALL 4 AXI_SKID_BUFFER MODES PASSED (0/0, 0/1, 1/0, 1/1)");
                    $display("========================================================");
                    $finish;
                end else begin
                    $fatal(1, "AXI_SKID_BUFFER VERIFICATION FAILED (passed=%4b)", mode_passed);
                end
            end
            begin
                repeat (100_000) @(posedge clk);
                $fatal(1, "WATCHDOG TIMEOUT (done=%4b)", mode_done);
            end
        join_any
        disable fork;
    end

endmodule
