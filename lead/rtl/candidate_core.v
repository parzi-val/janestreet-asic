`default_nettype none

`ifdef RESIDENT_CONTROLLER
module resident_rules_core (
    input wire link_mode, link_wr, link_rd,
    input wire [7:0] link_addr,
    input wire [15:0] link_data,
    output wire [15:0] link_q,
`else
module candidate_core (
`endif
    input  wire        clk, rst_n,
    input  wire        host_wr, host_rd,
    input  wire [7:0]  host_addr,
    input  wire [31:0] host_wdata,
    output reg  [31:0] host_rdata,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe,
    output wire        busy
);
    wire [31:0] read_0, read_1;
    wire [7:0] out_0, out_1, oe_0, oe_1;
    wire running_0, running_1, pending_0, pending_1;
    wire [6:0] key_0, key_1;
    reg [7:0] write_address;
    reg prefer_1, inflight, recipient;
    wire [15:0] action;

    wire select_0 = host_addr[7:4] == 0;
    wire select_1 = host_addr[7:4] == 1;
    wire ready_0 = pending_0 && !(inflight && !recipient);
    wire ready_1 = pending_1 && !(inflight && recipient);
    wire issue = ready_0 || ready_1;
    wire choose_1 = ready_1 && (!ready_0 || prefer_1);
    wire host_program = rst_n && host_wr && !running_0 && !running_1 && !inflight;
    wire write_table = host_program && host_addr == 8'h21;
    wire read_table = rst_n && issue;
    wire [7:0] address = write_table ? write_address :
                         choose_1 ? {1'b1, key_1} : {1'b0, key_0};

    assign busy = running_0 || running_1 || inflight;
    assign gpio_out = out_0 | out_1;
    assign gpio_oe = oe_0 | oe_1;

    rule_lane #(.LANE(1'b0)) lane_0 (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr && select_0), .host_rd(host_rd && select_0),
        .host_addr(host_addr[3:0]),
        .host_wdata(host_wdata), .host_rdata(read_0), .gpio_in(gpio_in),
        .gpio_out(out_0), .gpio_oe(oe_0), .running(running_0), .cold_pending(pending_0),
        .cold_key(key_0), .cold_done(inflight && !recipient), .cold_action(action)
    );
    rule_lane #(.LANE(1'b1)) lane_1 (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr && select_1), .host_rd(host_rd && select_1),
        .host_addr(host_addr[3:0]),
        .host_wdata(host_wdata), .host_rdata(read_1), .gpio_in(gpio_in),
        .gpio_out(out_1), .gpio_oe(oe_1), .running(running_1), .cold_pending(pending_1),
        .cold_key(key_1), .cold_done(inflight && recipient), .cold_action(action)
    );

    always @* begin
        if (select_0)
            host_rdata = read_0;
        else if (select_1)
            host_rdata = read_1;
        else if (host_addr == 8'h20)
            host_rdata = {24'b0, write_address};
        else
            host_rdata = 0;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_address <= 0;
            prefer_1 <= 0;
            inflight <= 0;
            recipient <= 0;
        end else begin
            if (host_program && host_addr == 8'h20)
                write_address <= host_wdata[7:0];
            else if (write_table)
                write_address <= write_address + 1'b1;
            inflight <= read_table;
            if (read_table) begin
                recipient <= choose_1;
                prefer_1 <= !choose_1;
            end
        end
    end

`ifdef RESIDENT_CONTROLLER
    assign link_q = action;
    wire write_mem = link_mode ? link_wr : write_table;
    wire read_mem = link_mode ? link_rd : read_table;
    wire [7:0] mem_address = link_mode ? link_addr : address;
    wire [15:0] mem_input = link_mode ? link_data : host_wdata[15:0];
`else
    wire write_mem = write_table;
    wire read_mem = read_table;
    wire [7:0] mem_address = address;
    wire [15:0] mem_input = host_wdata[15:0];
`endif
`ifdef RULES_IHP_SRAM
    RM_IHPSG13_1P_256x16_c2_bm_bist sram (
        .A_CLK(clk), .A_MEN(read_mem || write_mem), .A_DLY(1'b1),
        .A_WEN(write_mem), .A_REN(read_mem), .A_ADDR(mem_address),
        .A_DIN(mem_input), .A_DOUT(action), .A_BM(16'hffff),
        .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
        .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(8'h00),
        .A_BIST_DIN(16'h0000), .A_BIST_BM(16'h0000)
    );
`else
    reg [15:0] table_mem [0:255];
    reg [15:0] read_action;
    assign action = read_action;
    always @(posedge clk) begin
        if (write_mem)
            table_mem[mem_address] <= mem_input;
        if (read_mem)
            read_action <= table_mem[mem_address];
    end
`endif
endmodule

`default_nettype wire
