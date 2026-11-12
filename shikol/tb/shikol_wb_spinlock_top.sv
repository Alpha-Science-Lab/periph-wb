module shikol_wb_spinlock_top;

    localparam bit [31:0] BASE = 32'h0012_0200;
    localparam bit [31:0] SIZE = 32'h0000_0020;

    logic clk;
    logic rst;

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    wishbone_interface wb();

    shikol_wb_spinlock #(
        .ADDRESS(BASE),
        .SIZE(SIZE)
    ) dut (
        .clk(clk),
        .rst(rst),
        .wb(wb)
    );

    task automatic wb_write(input [31:0] addr, input [31:0] data);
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

    // The returned value is 0 when the lock was free and is now taken, 1 when it was already taken
    task automatic wb_read(input [31:0] addr, output [31:0] data, output logic err);
    begin
        @(posedge clk);
        wb.adr = addr;
        wb.we  = 1'b0;
        wb.cyc = 1'b1;
        wb.stb = 1'b1;
        wb.sel = 4'hF;

        wait (wb.ack);
        data = wb.dat_miso;
        err  = wb.err;
        @(posedge clk);

        wb.cyc = 1'b0;
        wb.stb = 1'b0;
        wb.adr = '0;
    end
    endtask

    int errors = 0;

    task automatic expect_read(input int lock, input [31:0] expected, input string what);
        logic [31:0] d;
        logic e;
    begin
        wb_read(BASE + lock, d, e);
        if (d !== expected || e) begin
            $display("FAIL: %s (lock %0d): expected %0d, got %0h, err=%b", what, lock, expected, d, e);
            errors++;
        end
    end
    endtask

    logic [31:0] rd;
    logic        rd_err;

    initial begin
        rst = 1;
        wb.adr      = 0;
        wb.sel      = 0;
        wb.dat_mosi = 0;
        wb.cyc      = 0;
        wb.stb      = 0;
        wb.we       = 0;

        repeat (10) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Acquire: first read wins, second sees it taken
        expect_read(0, 0, "first acquire");
        expect_read(0, 1, "second acquire while held");

        // Release by writing 0
        wb_write(BASE + 0, 32'd0);
        expect_read(0, 0, "acquire after release");

        // A write of 1 does not release
        wb_write(BASE + 0, 32'd1);
        expect_read(0, 1, "still held after writing 1");

        // Locks are independent
        expect_read(5, 0, "lock 5 free while lock 0 held");
        expect_read(6, 0, "lock 6 free while lock 5 held");
        wb_write(BASE + 5, 32'd0);
        expect_read(5, 0, "lock 5 reacquired");
        expect_read(6, 1, "lock 6 untouched by release of lock 5");

        // Every lock can be taken and released
        wb_write(BASE + 0, 32'd0);
        wb_write(BASE + 5, 32'd0);
        wb_write(BASE + 6, 32'd0);
        for (int i = 0; i < 32; i++) expect_read(i, 0, "acquire all");
        for (int i = 0; i < 32; i++) expect_read(i, 1, "all held");
        for (int i = 0; i < 32; i++) wb_write(BASE + i, 32'd0);
        for (int i = 0; i < 32; i++) expect_read(i, 0, "acquire all after release");

        // Out-of-range access reports an error and leaves the locks alone
        wb_read(BASE + SIZE, rd, rd_err);
        if (!rd_err) begin
            $display("FAIL: access past the window did not raise err");
            errors++;
        end
        expect_read(0, 1, "lock 0 unchanged by out-of-range access");

        // Reset clears every lock
        rst = 1;
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);
        expect_read(0, 0, "lock 0 free after reset");
        expect_read(31, 0, "lock 31 free after reset");

        if (errors == 0) begin
            $display("ALL SHIKOL TESTS PASSED SUCCESSFULLY!");
            $finish;
        end
        else begin
            $fatal(1, "%0d SHIKOL TEST(S) FAILED", errors);
        end
    end

    initial begin
        #1000000;
        $fatal(1, "SHIKOL TEST TIMEOUT");
    end

endmodule
