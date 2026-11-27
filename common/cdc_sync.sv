/*
 * Clock Domain Crossing (CDC) Synchronizer
 * Organization: Alpha Science Lab
 *
 * A standard 2-stage synchronizer for safely passing signals from
 * one clock domain to another. Uses metastability-hardened flip-flops
 * to prevent setup/hold violations.
 *
 * Usage: Instantiate for each clock domain boundary.
 * Latency: 2 clk cycles
 */

module cdc_sync #(
    parameter int WIDTH = 1
)(
    input  logic clk,
    input  logic rst,
    input  logic [WIDTH-1:0] async_in,
    output logic [WIDTH-1:0] sync_out
);

    logic [WIDTH-1:0] sync_stage1;
    logic [WIDTH-1:0] sync_stage2;

    // (* ASYNC_REG="true" *) can be added for FPGA tools
    // to prevent optimization that defeats the synchronizer
    
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            sync_stage1 <= '0;
            sync_stage2 <= '0;
        end else begin
            sync_stage1 <= async_in;
            sync_stage2 <= sync_stage1;
        end
    end

    assign sync_out = sync_stage2;

endmodule
