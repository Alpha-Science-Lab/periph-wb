/* SPI mode, prescaler and FIFO_DEPTH test for karnaphuli_wb_spi
 * Organization: Alpha Science Lab
 *
 * Unlike a MOSI->MISO loopback, this bench uses an SPI slave model that follows
 * CPOL/CPHA, so a wrong edge or a lost bit shows up on either side.
 *
 * Checks, for every mode 0..3 and several prescalers:
 *   - bytes received by the slave equal the bytes written by the master
 *   - bytes received by the master equal the bytes sent by the slave
 *   - MOSI is stable across the slave's sampling edge
 *   - SCLK idles at CPOL
 * Then AUTO_CS: chip select is low only for the duration of one burst.
 * Then the interrupt enable bit and the sticky RX / TX overrun flags.
 * Then, on a FIFO_DEPTH = 256 instance: full is raised at 256 entries (not 16)
 * and all 256 bytes arrive in order.
 */

`timescale 1ns/1ps

module karnaphuli_wb_spi_modes_test;

    logic clk = 0;
    logic rst;
    always #20 clk = ~clk;

    localparam logic [31:0] CTRL      = 32'h00;
    localparam logic [31:0] PRESCALER = 32'h01;
    localparam logic [31:0] STATUS    = 32'h02;
    localparam logic [31:0] DATA      = 32'h03;
    localparam logic [31:0] CS        = 32'h04;

    localparam int BIG_DEPTH = 256;

    // The engine compensates for the MISO synchronizer, so prescaler 0 must work
    localparam int MIN_PRESCALER = 0;

    int errors = 0;

    //---------------------------------------------
    // DUT A: default 16-deep FIFO, DUT B: 256-deep FIFO
    //---------------------------------------------
    wishbone_interface wb_a();
    wishbone_interface wb_b();

    logic       intr_a;
    /* verilator lint_off UNUSEDSIGNAL */
    logic       intr_b;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0] cs_n_a, cs_n_b;
    logic       sclk_a, sclk_b;
    logic       mosi_a, mosi_b;
    logic       miso_a, miso_b;

    karnaphuli_wb_spi #(
        .START_ADDRESS(32'd0), .NUM_SLAVES(8), .FIFO_DEPTH(16)
    ) dut_a (
        .clk(clk), .rst(rst), .wb(wb_a.slave), .intr(intr_a),
        .spi_cs_n(cs_n_a), .spi_sclk(sclk_a), .spi_mosi(mosi_a), .spi_miso(miso_a)
    );

    karnaphuli_wb_spi #(
        .START_ADDRESS(32'd0), .NUM_SLAVES(8), .FIFO_DEPTH(BIG_DEPTH)
    ) dut_b (
        .clk(clk), .rst(rst), .wb(wb_b.slave), .intr(intr_b),
        .spi_cs_n(cs_n_b), .spi_sclk(sclk_b), .spi_mosi(mosi_b), .spi_miso(miso_b)
    );

    //---------------------------------------------
    // SPI slave model (one per DUT)
    //---------------------------------------------
    logic cpol, cpha;

    logic [7:0] sa_tx [$];
    logic [7:0] sa_rx [$];
    logic [7:0] sb_tx [$];
    logic [7:0] sb_rx [$];

    logic [7:0] sa_cur, sa_sh;
    int         sa_bit;
    logic       mosi_a_pre;
    int         sa_hold_viol;

    logic [7:0] sb_cur, sb_sh;
    int         sb_bit;

    function automatic logic [7:0] next_a();
        if (sa_tx.size() != 0) return sa_tx.pop_front();
        return 8'hFF;
    endfunction

    function automatic logic [7:0] next_b();
        if (sb_tx.size() != 0) return sb_tx.pop_front();
        return 8'hFF;
    endfunction

    int cs_falls = 0;
    always @(negedge cs_n_a[0]) cs_falls++;

    // Value of MOSI just before each system clock edge
    always @(posedge clk) mosi_a_pre <= mosi_a;

    always @(negedge cs_n_a[0]) begin
        sa_bit = 7;
        sa_cur = next_a();
        if (!cpha) miso_a = sa_cur[7];
    end

    always @(sclk_a) begin
        if (!cs_n_a[0] && !rst) begin
            if (sclk_a != cpol) begin
                // leading edge
                if (!cpha) begin
                    sa_sh[sa_bit] = mosi_a_pre;
                    if (mosi_a_pre !== mosi_a) sa_hold_viol++;
                end else begin
                    miso_a = sa_cur[sa_bit];
                end
            end else begin
                // trailing edge
                if (cpha) begin
                    sa_sh[sa_bit] = mosi_a_pre;
                    if (mosi_a_pre !== mosi_a) sa_hold_viol++;
                end
                if (sa_bit == 0) begin
                    sa_rx.push_back(sa_sh);
                    sa_bit = 7;
                    sa_cur = next_a();
                end else begin
                    sa_bit--;
                end
                if (!cpha) miso_a = sa_cur[sa_bit];
            end
        end
    end

    // Slave B only runs mode 0
    always @(negedge cs_n_b[0]) begin
        sb_bit = 7;
        sb_cur = next_b();
        miso_b = sb_cur[7];
    end

    always @(posedge sclk_b) if (!cs_n_b[0] && !rst) sb_sh[sb_bit] = mosi_b;

    always @(negedge sclk_b) begin
        if (!cs_n_b[0] && !rst) begin
            if (sb_bit == 0) begin
                sb_rx.push_back(sb_sh);
                sb_bit = 7;
                sb_cur = next_b();
            end else begin
                sb_bit--;
            end
            miso_b = sb_cur[sb_bit];
        end
    end

    //---------------------------------------------
    // Wishbone tasks
    //---------------------------------------------
    // The bus is driven and sampled on the falling edge, so there is no race with the DUT
    task automatic wr_a(input logic [31:0] addr, input logic [31:0] data);
        @(negedge clk);
        wb_a.adr = addr; wb_a.dat_mosi = data; wb_a.we = 1'b1;
        wb_a.cyc = 1'b1; wb_a.stb = 1'b1; wb_a.sel = 4'hF;
        do @(negedge clk); while (!wb_a.ack);
        @(negedge clk);
        wb_a.cyc = 1'b0; wb_a.stb = 1'b0; wb_a.we = 1'b0;
    endtask

    task automatic rd_a(input logic [31:0] addr, output logic [31:0] data);
        @(negedge clk);
        wb_a.adr = addr; wb_a.we = 1'b0;
        wb_a.cyc = 1'b1; wb_a.stb = 1'b1; wb_a.sel = 4'hF;
        do @(negedge clk); while (!wb_a.ack);
        data = wb_a.dat_miso;
        @(negedge clk);
        wb_a.cyc = 1'b0; wb_a.stb = 1'b0;
    endtask

    // The bus is driven and sampled on the falling edge, so there is no race with the DUT
    task automatic wr_b(input logic [31:0] addr, input logic [31:0] data);
        @(negedge clk);
        wb_b.adr = addr; wb_b.dat_mosi = data; wb_b.we = 1'b1;
        wb_b.cyc = 1'b1; wb_b.stb = 1'b1; wb_b.sel = 4'hF;
        do @(negedge clk); while (!wb_b.ack);
        @(negedge clk);
        wb_b.cyc = 1'b0; wb_b.stb = 1'b0; wb_b.we = 1'b0;
    endtask

    task automatic rd_b(input logic [31:0] addr, output logic [31:0] data);
        @(negedge clk);
        wb_b.adr = addr; wb_b.we = 1'b0;
        wb_b.cyc = 1'b1; wb_b.stb = 1'b1; wb_b.sel = 4'hF;
        do @(negedge clk); while (!wb_b.ack);
        data = wb_b.dat_miso;
        @(negedge clk);
        wb_b.cyc = 1'b0; wb_b.stb = 1'b0;
    endtask

    task automatic wait_idle_a();
        logic [31:0] st;
        int guard = 0;
        do begin
            rd_a(STATUS, st);
            guard++;
        end while ((st[0] || !st[2]) && guard < 100000);
        if (guard >= 100000) begin
            $display("  [FAIL] timeout waiting for idle (status=%h)", st);
            errors++;
        end
    endtask

    task automatic wait_idle_b();
        logic [31:0] st;
        int guard = 0;
        do begin
            rd_b(STATUS, st);
            guard++;
        end while ((st[0] || !st[2]) && guard < 400000);
        if (guard >= 400000) begin
            $display("  [FAIL] timeout waiting for idle (status=%h)", st);
            errors++;
        end
    endtask

    //---------------------------------------------
    // One transfer of N bytes in a given mode / prescaler
    //---------------------------------------------
    localparam int N = 4;
    logic [7:0] m_tx [N] = '{8'hA5, 8'h3C, 8'h81, 8'h7E};
    logic [7:0] s_tx [N] = '{8'h5A, 8'hC3, 8'h18, 8'hE7};

    task automatic run_mode(input int mode, input int presc, output int bad);
        logic [31:0] d;
        bad = 0;

        cpol = mode[1];
        cpha = mode[0];

        sa_tx.delete();
        sa_rx.delete();
        sa_hold_viol = 0;
        for (int i = 0; i < N; i++) sa_tx.push_back(s_tx[i]);

        wr_a(PRESCALER, presc);
        wr_a(CTRL, {29'd0, cpha, cpol, 1'b0});   // set mode with the engine disabled
        wr_a(CTRL, {29'd0, cpha, cpol, 1'b1});
        repeat (4) @(posedge clk);

        if (sclk_a !== cpol) begin
            $display("  [FAIL] mode %0d: SCLK idle level %b, expected %b", mode, sclk_a, cpol);
            bad++;
        end

        wr_a(CS, 32'hFE);
        repeat (4) @(posedge clk);
        for (int i = 0; i < N; i++) wr_a(DATA, {24'd0, m_tx[i]});
        wait_idle_a();
        repeat (4) @(posedge clk);
        wr_a(CS, 32'hFF);

        if (intr_a !== 1'b0) begin
            $display("  [FAIL] mode %0d presc %0d: interrupt raised with IE = 0", mode, presc);
            bad++;
        end

        if (sa_rx.size() != N) begin
            $display("  [FAIL] mode %0d presc %0d: slave saw %0d bytes, expected %0d",
                     mode, presc, sa_rx.size(), N);
            bad++;
        end
        for (int i = 0; i < N; i++) begin
            if (i < sa_rx.size() && sa_rx[i] !== m_tx[i]) begin
                $display("  [FAIL] mode %0d presc %0d: slave byte %0d = %h, master sent %h",
                         mode, presc, i, sa_rx[i], m_tx[i]);
                bad++;
            end
            rd_a(DATA, d);
            if (d[7:0] !== s_tx[i]) begin
                $display("  [FAIL] mode %0d presc %0d: master byte %0d = %h, slave sent %h",
                         mode, presc, i, d[7:0], s_tx[i]);
                bad++;
            end
        end
        if (sa_hold_viol != 0) begin
            $display("  [FAIL] mode %0d presc %0d: MOSI changed on the sampling edge %0d times",
                     mode, presc, sa_hold_viol);
            bad++;
        end

        rd_a(STATUS, d);
        if (!d[4]) begin
            $display("  [FAIL] mode %0d presc %0d: RX FIFO not empty after reads (status=%h)",
                     mode, presc, d);
            bad++;
        end

        wr_a(CTRL, 32'd0);
        repeat (4) @(posedge clk);
    endtask

    //---------------------------------------------
    // Test sequence
    //---------------------------------------------
    int presc_list [5] = '{MIN_PRESCALER, 1, 2, 4, 11};

    initial begin
        logic [31:0] d;
        int bad;

        if ($test$plusargs("trace")) begin
            $dumpfile("karnaphuli_wb_spi_modes_test.vcd");
            $dumpvars(0, karnaphuli_wb_spi_modes_test);
        end

        rst = 1;
        cpol = 0; cpha = 0;
        miso_a = 1'b1; miso_b = 1'b1;
        sa_bit = 7; sb_bit = 7; sa_cur = 8'hFF; sb_cur = 8'hFF;
        sa_sh = '0; sb_sh = '0; sa_hold_viol = 0;
        wb_a.cyc = 0; wb_a.stb = 0; wb_a.we = 0; wb_a.sel = 0; wb_a.adr = 0; wb_a.dat_mosi = 0;
        wb_b.cyc = 0; wb_b.stb = 0; wb_b.we = 0; wb_b.sel = 0; wb_b.adr = 0; wb_b.dat_mosi = 0;
        repeat (5) @(posedge clk);
        rst = 0;
        repeat (5) @(posedge clk);

        $display("== SPI modes x prescalers ==");
        for (int mode = 0; mode < 4; mode++) begin
            for (int p = 0; p < 5; p++) begin
                run_mode(mode, presc_list[p], bad);
                $display("  %s  mode %0d (CPOL=%0d CPHA=%0d) prescaler %0d",
                         bad == 0 ? "PASS" : "FAIL", mode, mode[1], mode[0], presc_list[p]);
                errors += bad;
            end
        end

        $display("== AUTO_CS ==");
        bad = 0;
        cpol = 0; cpha = 0;
        sa_tx.delete(); sa_rx.delete();
        for (int i = 0; i < N; i++) sa_tx.push_back(s_tx[i]);
        wr_a(PRESCALER, 4);
        wr_a(CTRL, 32'h9);                      // enable + AUTO_CS, mode 0
        wr_a(CS, 32'hFE);
        repeat (8) @(posedge clk);
        if (cs_n_a !== 8'hFF) begin
            $display("  [FAIL] CS asserted while idle (cs_n=%h)", cs_n_a);
            bad++;
        end
        cs_falls = 0;
        for (int i = 0; i < N; i++) wr_a(DATA, {24'd0, m_tx[i]});
        repeat (8) @(posedge clk);
        if (cs_n_a !== 8'hFE) begin
            $display("  [FAIL] CS not asserted during the transfer (cs_n=%h)", cs_n_a);
            bad++;
        end
        wait_idle_a();
        repeat (8) @(posedge clk);
        if (cs_n_a !== 8'hFF) begin
            $display("  [FAIL] CS not released after the transfer (cs_n=%h)", cs_n_a);
            bad++;
        end
        if (cs_falls != 1) begin
            $display("  [FAIL] CS fell %0d times during one burst, expected 1", cs_falls);
            bad++;
        end
        for (int i = 0; i < N; i++) begin
            if (i >= sa_rx.size() || sa_rx[i] !== m_tx[i]) begin
                $display("  [FAIL] slave byte %0d wrong", i);
                bad++;
            end
            rd_a(DATA, d);
            if (d[7:0] !== s_tx[i]) begin
                $display("  [FAIL] master byte %0d = %h, slave sent %h", i, d[7:0], s_tx[i]);
                bad++;
            end
        end
        wr_a(CTRL, 32'd0);
        wr_a(CS, 32'hFF);
        $display("  %s  AUTO_CS", bad == 0 ? "PASS" : "FAIL");
        errors += bad;

        $display("== Interrupt enable ==");
        bad = 0;
        sa_tx.delete(); sa_rx.delete();
        sa_tx.push_back(8'h42);
        wr_a(PRESCALER, 4);
        wr_a(CTRL, 32'h11);                     // enable + IE, mode 0
        rd_a(CTRL, d);
        if (d[4:0] !== 5'h11) begin
            $display("  [FAIL] CTRL reads back %h, expected 11", d[4:0]);
            bad++;
        end
        if (intr_a !== 1'b0) begin
            $display("  [FAIL] interrupt raised with an empty RX FIFO");
            bad++;
        end
        wr_a(CS, 32'hFE);
        wr_a(DATA, 32'h99);
        wait_idle_a();
        repeat (2) @(posedge clk);
        if (intr_a !== 1'b1) begin
            $display("  [FAIL] no interrupt with IE = 1 and RX data waiting");
            bad++;
        end
        wr_a(CTRL, 32'h01);                     // IE off masks it
        repeat (2) @(posedge clk);
        if (intr_a !== 1'b0) begin
            $display("  [FAIL] interrupt not masked by IE = 0");
            bad++;
        end
        wr_a(CTRL, 32'h11);
        rd_a(DATA, d);                          // reading the byte removes the cause
        repeat (2) @(posedge clk);
        if (d[7:0] !== 8'h42 || intr_a !== 1'b0) begin
            $display("  [FAIL] data %h (expected 42) or interrupt still high after the read", d[7:0]);
            bad++;
        end
        wr_a(CS, 32'hFF);
        wr_a(CTRL, 32'd0);
        $display("  %s  interrupt enable", bad == 0 ? "PASS" : "FAIL");
        errors += bad;

        $display("== Overrun flags ==");
        bad = 0;
        sa_tx.delete(); sa_rx.delete();
        for (int i = 0; i < 17; i++) sa_tx.push_back(8'(8'hC0 + i));
        rd_a(STATUS, d);
        if (d[6:5] !== 2'b00) begin
            $display("  [FAIL] overrun flags set before any overrun (status=%h)", d);
            bad++;
        end
        // TX overrun: 17 writes into a 16-deep FIFO while the engine is off
        for (int i = 0; i < 17; i++) wr_a(DATA, i);
        rd_a(STATUS, d);
        if (d[6] !== 1'b1 || d[5] !== 1'b0) begin
            $display("  [FAIL] TX overrun not flagged after 17 writes (status=%h)", d);
            bad++;
        end
        wr_a(STATUS, 32'h20);                   // clears RX overrun only
        rd_a(STATUS, d);
        if (d[6] !== 1'b1) begin
            $display("  [FAIL] TX overrun cleared by writing the RX overrun bit");
            bad++;
        end
        wr_a(STATUS, 32'h40);
        rd_a(STATUS, d);
        if (d[6] !== 1'b0) begin
            $display("  [FAIL] TX overrun not cleared by writing 1 to STATUS[6]");
            bad++;
        end
        // RX overrun: 16 bytes fill the RX FIFO, the 17th is dropped
        wr_a(CS, 32'hFE);
        wr_a(CTRL, 32'h01);
        wait_idle_a();
        rd_a(STATUS, d);
        if (d[5] !== 1'b0 || d[3] !== 1'b1) begin
            $display("  [FAIL] after 16 bytes: expected RX full without overrun (status=%h)", d);
            bad++;
        end
        wr_a(DATA, 32'hAB);
        wait_idle_a();
        rd_a(STATUS, d);
        if (d[5] !== 1'b1) begin
            $display("  [FAIL] RX overrun not flagged after the 17th byte (status=%h)", d);
            bad++;
        end
        for (int i = 0; i < 16; i++) begin
            rd_a(DATA, d);
            if (d[7:0] !== 8'(8'hC0 + i)) begin
                $display("  [FAIL] RX byte %0d = %h after overrun, expected %h", i, d[7:0], 8'(8'hC0 + i));
                bad++;
                break;
            end
        end
        rd_a(STATUS, d);
        if (d[5] !== 1'b1 || d[4] !== 1'b1) begin
            $display("  [FAIL] RX overrun must stay set until cleared (status=%h)", d);
            bad++;
        end
        wr_a(STATUS, 32'h20);
        rd_a(STATUS, d);
        if (d[5] !== 1'b0) begin
            $display("  [FAIL] RX overrun not cleared by writing 1 to STATUS[5]");
            bad++;
        end
        wr_a(CS, 32'hFF);
        wr_a(CTRL, 32'd0);
        $display("  %s  overrun flags", bad == 0 ? "PASS" : "FAIL");
        errors += bad;

        $display("== FIFO_DEPTH = %0d ==", BIG_DEPTH);
        bad = 0;
        for (int i = 0; i < BIG_DEPTH; i++) sb_tx.push_back(8'(255 - i));
        wr_b(PRESCALER, MIN_PRESCALER);
        wr_b(CTRL, 32'd0);                      // engine off: fill the TX FIFO
        wr_b(CS, 32'hFE);
        for (int i = 0; i < BIG_DEPTH; i++) begin
            rd_b(STATUS, d);
            if (d[1]) begin
                $display("  [FAIL] TX full after only %0d writes", i);
                bad++;
                break;
            end
            wr_b(DATA, i);
        end
        rd_b(STATUS, d);
        if (!d[1]) begin
            $display("  [FAIL] TX not full after %0d writes (status=%h)", BIG_DEPTH, d);
            bad++;
        end
        wr_b(DATA, 32'hEE);                     // must be dropped, FIFO is full
        rd_b(STATUS, d);
        if (!d[6]) begin
            $display("  [FAIL] TX overrun not flagged on the write into a full FIFO");
            bad++;
        end
        wr_b(CTRL, 32'd1);
        wait_idle_b();
        wr_b(CS, 32'hFF);

        if (sb_rx.size() != BIG_DEPTH) begin
            $display("  [FAIL] slave saw %0d bytes, expected %0d", sb_rx.size(), BIG_DEPTH);
            bad++;
        end
        for (int i = 0; i < BIG_DEPTH && i < sb_rx.size(); i++) begin
            if (sb_rx[i] !== 8'(i)) begin
                $display("  [FAIL] slave byte %0d = %h, expected %h", i, sb_rx[i], 8'(i));
                bad++;
                break;
            end
        end
        rd_b(STATUS, d);
        if (!d[3]) begin
            $display("  [FAIL] RX not full after %0d bytes (status=%h)", BIG_DEPTH, d);
            bad++;
        end
        for (int i = 0; i < BIG_DEPTH; i++) begin
            rd_b(DATA, d);
            if (d[7:0] !== 8'(255 - i)) begin
                $display("  [FAIL] master byte %0d = %h, expected %h", i, d[7:0], 8'(255 - i));
                bad++;
                break;
            end
        end
        $display("  %s  FIFO_DEPTH %0d", bad == 0 ? "PASS" : "FAIL", BIG_DEPTH);
        errors += bad;

        if (errors != 0) $fatal(1, "karnaphuli_wb_spi_modes_test: %0d error(s)", errors);
        $display("karnaphuli_wb_spi_modes_test: ALL PASSED");
        $finish;
    end

    initial begin
        #2s;
        $fatal(1, "karnaphuli_wb_spi_modes_test: global timeout");
    end

endmodule
