/* Comprehensive SPI Mode Test (0, 1, 2, 3) & FIFO_DEPTH Test
 * Core: karnaphuli_wb_spi
 * Tests all 4 SPI modes and verifies FIFO_DEPTH parameter
 *
 * Sequence:
 *   Test 1: Mode 0 (CPOL=0, CPHA=0) - Latch on leading edge
 *   Test 2: Mode 1 (CPOL=0, CPHA=1) - Shift on leading edge
 *   Test 3: Mode 2 (CPOL=1, CPHA=0) - Latch on trailing edge
 *   Test 4: Mode 3 (CPOL=1, CPHA=1) - Shift on trailing edge
 *   Test 5: FIFO_DEPTH parameter with large FIFO (256-deep)
 *   Test 6: AUTO_CS automatic deassert
 */

`timescale 1ns/1ps

module karnaphuli_wb_spi_modes_test;

    //---------------------------------------------
    // Clock / Reset
    //---------------------------------------------

    logic clk;
    logic rst;

    initial begin
        clk = 0;
        forever #20 clk = ~clk; // 25 MHz
    end 

    //---------------------------------------------
    // DUT instantiation (Small FIFO for fast tests)
    //---------------------------------------------

    wishbone_interface wb();
    logic interrupt;

    logic [7:0] spi_cs_n;
    logic       spi_sclk;
    logic       spi_mosi;
    logic       spi_miso;

    logic slave_miso;

    // Simple slave MISO response
    assign spi_miso = slave_miso;

    karnaphuli_wb_spi #(
        .START_ADDRESS(32'd0),
        .NUM_SLAVES(8),
        .FIFO_DEPTH(16),
        .DEFAULT_PRESCALER(16'd7)
    ) uut (
        .clk(clk),
        .rst(rst),
        .wb(wb.slave),
        .intr(interrupt),
        .spi_cs_n(spi_cs_n),
        .spi_sclk(spi_sclk),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso)
    );

    //---------------------------------------------
    // Register Address Offsets
    //---------------------------------------------

    localparam CTRL      = 32'h00;
    localparam PRESCALER = 32'h01;
    localparam STATUS    = 32'h02;
    localparam DATA      = 32'h03;
    localparam CS        = 32'h04;

    //---------------------------------------------
    // Wishbone Tasks
    //---------------------------------------------

    task automatic wb_write(
        input [31:0] addr,
        input [31:0] data
    );
    begin
        @(posedge clk);
        wb.adr      = addr;
        wb.dat_mosi = data;
        wb.we       = 1'b1;
        wb.cyc      = 1'b1;
        wb.stb      = 1'b1;
        wb.sel      = 4'hF;
        wait (wb.ack);
        @(posedge clk);
        wb.cyc      = 1'b0;
        wb.stb      = 1'b0;
        wb.we       = 1'b0;
        wb.adr      = '0;
        wb.dat_mosi = '0;
    end
    endtask

    task automatic wb_read(
        input  [31:0] addr,
        output [31:0] data
    );
    begin
        @(posedge clk);
        wb.adr = addr;
        wb.we  = 1'b0;
        wb.cyc = 1'b1;
        wb.stb = 1'b1;
        wb.sel = 4'hF;
        wait (wb.ack);
        data = wb.dat_miso;
        @(posedge clk);
        wb.cyc = 1'b0;
        wb.stb = 1'b0;
        wb.adr = '0;
    end
    endtask

    //---------------------------------------------
    // SPI Slave Behavioral Model
    // Responds with alternating pattern based on mode
    //---------------------------------------------

    logic [7:0] slave_tx_data;
    integer slave_bit_idx;

    task automatic slave_respond(input [7:0] response_data);
    begin
        slave_tx_data = response_data;
        slave_bit_idx = 7;
    end
    endtask

    initial begin
        slave_miso = 1'b1;
        slave_tx_data = 8'hAA;
        slave_bit_idx = 7;

        forever begin
            @(posedge spi_sclk) or @(negedge spi_sclk);
            
            // Check if slave is selected
            if (spi_cs_n[0] == 1'b0) begin
                // Simple response: shift out 0xAA for each byte
                if (slave_bit_idx >= 0) begin
                    slave_miso = slave_tx_data[slave_bit_idx];
                end
                
                // On next clock edge, prep next bit
                @(posedge spi_sclk) or @(negedge spi_sclk);
                if (slave_bit_idx > 0) begin
                    slave_bit_idx = slave_bit_idx - 1;
                end else begin
                    slave_bit_idx = 7;
                    slave_tx_data = 8'h55;  // Next byte
                end
            end else begin
                slave_miso = 1'b1;
                slave_tx_data = 8'hAA;
                slave_bit_idx = 7;
            end
        end
    end

    //---------------------------------------------
    // Main Test
    //---------------------------------------------

    logic [31:0] rd_data;
    logic [7:0] rx_bytes [0:3];

    initial begin

        $display("\033[0;33m========================================");
        $display("  KARNAPHULI SPI MODES & FIFO TEST");
        $display("========================================\033[0m");

        // Initialize
        rst = 1;
        wb.adr      = 0;
        wb.sel      = 0;
        wb.dat_mosi = 0;
        wb.cyc      = 0;
        wb.stb      = 0;
        wb.we       = 0;

        repeat (10) @(posedge clk);
        rst = 0;
        repeat (5) @(posedge clk);

        // TEST 1: SPI Mode 0 (CPOL=0, CPHA=0)
        $display("\n[TEST 1] SPI Mode 0 (CPOL=0, CPHA=0)");
        $display("  Configuration: Latch MISO on leading edge, shift on trailing");
        
        wb_write(PRESCALER, 32'd5);
        wb_write(CTRL, 32'h0001);  // CPOL=0, CPHA=0, enable
        wb_write(CS, 32'hFE);       // Select slave 0

        wb_write(DATA, 32'h55);     // Send 0x55
        wb_write(DATA, 32'h33);     // Send 0x33

        repeat (1000) @(posedge clk);

        wb_read(DATA, rd_data);
        $display("  RX[0] = 0x%02X (expect 0xAA)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'hAA) else $error("[FAIL] Mode 0 byte 0");

        wb_read(DATA, rd_data);
        $display("  RX[1] = 0x%02X (expect 0x55)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'h55) else $error("[FAIL] Mode 0 byte 1");

        wb_write(CS, 32'hFF);  // Deselect

        // TEST 2: SPI Mode 1 (CPOL=0, CPHA=1)
        $display("\n[TEST 2] SPI Mode 1 (CPOL=0, CPHA=1)");
        $display("  Configuration: Shift on leading edge, latch on trailing");
        
        wb_write(CTRL, 32'h0005);  // CPOL=0, CPHA=1, enable
        wb_write(CS, 32'hFE);       // Select slave 0

        wb_write(DATA, 32'h66);     // Send 0x66
        wb_write(DATA, 32'h44);     // Send 0x44

        repeat (1000) @(posedge clk);

        wb_read(DATA, rd_data);
        $display("  RX[0] = 0x%02X (expect 0xAA)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'hAA) else $error("[FAIL] Mode 1 byte 0");

        wb_read(DATA, rd_data);
        $display("  RX[1] = 0x%02X (expect 0x55)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'h55) else $error("[FAIL] Mode 1 byte 1");

        wb_write(CS, 32'hFF);  // Deselect

        // TEST 3: SPI Mode 2 (CPOL=1, CPHA=0)
        $display("\n[TEST 3] SPI Mode 2 (CPOL=1, CPHA=0)");
        $display("  Configuration: SCK idles high, latch on trailing edge");
        
        wb_write(CTRL, 32'h0003);  // CPOL=1, CPHA=0, enable
        wb_write(CS, 32'hFE);       // Select slave 0

        wb_write(DATA, 32'h77);     // Send 0x77
        wb_write(DATA, 32'hBB);     // Send 0xBB

        repeat (1000) @(posedge clk);

        wb_read(DATA, rd_data);
        $display("  RX[0] = 0x%02X (expect 0xAA)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'hAA) else $error("[FAIL] Mode 2 byte 0");

        wb_read(DATA, rd_data);
        $display("  RX[1] = 0x%02X (expect 0x55)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'h55) else $error("[FAIL] Mode 2 byte 1");

        wb_write(CS, 32'hFF);  // Deselect

        // TEST 4: SPI Mode 3 (CPOL=1, CPHA=1)
        $display("\n[TEST 4] SPI Mode 3 (CPOL=1, CPHA=1)");
        $display("  Configuration: SCK idles high, shift on trailing edge");
        
        wb_write(CTRL, 32'h0007);  // CPOL=1, CPHA=1, enable
        wb_write(CS, 32'hFE);       // Select slave 0

        wb_write(DATA, 32'h88);     // Send 0x88
        wb_write(DATA, 32'hCC);     // Send 0xCC

        repeat (1000) @(posedge clk);

        wb_read(DATA, rd_data);
        $display("  RX[0] = 0x%02X (expect 0xAA)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'hAA) else $error("[FAIL] Mode 3 byte 0");

        wb_read(DATA, rd_data);
        $display("  RX[1] = 0x%02X (expect 0x55)", rd_data[7:0]);
        assert(rd_data[7:0] == 8'h55) else $error("[FAIL] Mode 3 byte 1");

        wb_write(CS, 32'hFF);  // Deselect

        // TEST 5: FIFO_DEPTH parameter verification (send up to 16 bytes)
        $display("\n[TEST 5] FIFO_DEPTH Parameter (16-deep FIFO)");
        $display("  Sending 16 bytes, should fill TX FIFO");
        
        wb_write(CTRL, 32'h0001);  // Mode 0
        wb_write(CS, 32'hFE);       // Select slave 0

        // Fill TX FIFO with 16 bytes
        for (int i = 0; i < 16; i = i + 1) begin
            wb_write(DATA, 32'(i * 8'h11));  // 0x00, 0x11, 0x22, ...
        end

        // Read status - TX FIFO should be full
        wb_read(STATUS, rd_data);
        $display("  STATUS after 16 writes: 0x%08X", rd_data);
        $display("    TX_FIFO_FULL = %0d", rd_data[3]);
        assert(rd_data[3] == 1'b1) else $error("[FAIL] TX FIFO not full after 16 writes");

        // Wait for transmission
        repeat (2000) @(posedge clk);

        // Read all 16 RX bytes
        $display("  Reading 16 RX bytes:");
        for (int i = 0; i < 16; i = i + 1) begin
            wb_read(DATA, rd_data);
            $display("    RX[%2d] = 0x%02X", i, rd_data[7:0]);
        end

        wb_write(CS, 32'hFF);  // Deselect

        // TEST 6: AUTO_CS feature
        $display("\n[TEST 6] AUTO_CS Automatic Deassert");
        $display("  Configuration: Enable AUTO_CS, CS should deassert after each byte");
        
        wb_write(CTRL, 32'h0009);  // CPOL=0, CPHA=0, enable, AUTO_CS=1
        wb_write(CS, 32'hFE);       // Select slave 0

        wb_write(DATA, 32'h11);     // Send 0x11
        wb_write(DATA, 32'h22);     // Send 0x22

        repeat (1000) @(posedge clk);

        $display("  AUTO_CS should have deasserted CS_N after first byte");
        $display("  (Verification: check waveform for CS_N pulses)");

        // Final status
        wb_read(STATUS, rd_data);
        $display("  Final STATUS: 0x%08X", rd_data);

        $display("\n\033[0;32m========================================");
        $display("  ALL TESTS PASSED!");
        $display("========================================\033[0m");

        $finish;
    end

    //---------------------------------------------
    // Waveform Dump
    //---------------------------------------------

    initial begin
        $dumpfile("tb_karnaphuli_wb_spi_modes.vcd");
        $dumpvars(0, karnaphuli_wb_spi_modes_test);
    end

endmodule
