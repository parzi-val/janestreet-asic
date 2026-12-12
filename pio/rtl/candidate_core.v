`default_nettype none

module candidate_core (
    input wire clk,
    input wire rst_n,
    input wire host_wr,
    input wire host_rd,
    input wire [7:0] host_addr,
    input wire [31:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
    output wire [7:0] gpio_out,
    output wire [7:0] gpio_oe
);
    reg [31:0] ticks;
    reg [7:0] gpio_prev;
    reg [7:0] lane1_pins;
    reg [7:0] assigned_pins;
    wire unused_host_wdata = &{1'b0, host_wdata[31:20]};
    wire [1:0] running;
    wire [7:0] lane0_out, lane1_out, lane0_oe, lane1_oe;
    wire [31:0] lane0_data, lane1_data;
    wire [7:0] lane0_pins = assigned_pins & ~lane1_pins;
    wire [7:0] lane1_owned = assigned_pins & lane1_pins;

    assign gpio_out = (lane0_out & lane0_pins) | (lane1_out & lane1_owned);
    assign gpio_oe = (lane0_oe & lane0_pins) | (lane1_oe & lane1_owned);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ticks <= 0;
            gpio_prev <= 0;
            lane1_pins <= 0;
            assigned_pins <= 8'hff;
        end else begin
            ticks <= ticks + 1'b1;
            gpio_prev <= gpio_in;
            if (host_wr && host_addr == 8'h20 && running == 0) begin
                lane1_pins <= host_wdata[7:0];
                assigned_pins <= host_wdata[15:8];
            end
        end
    end

    always @* begin
        case (host_addr[7:4])
            4'h0: host_rdata = lane0_data;
            4'h1: host_rdata = lane1_data;
            default: host_rdata = (host_addr == 8'h20)
                ? {16'b0, assigned_pins, lane1_pins} : 32'b0;
        endcase
    end

    pio_lane lane0 (
        .clk(clk), .rst_n(rst_n),
        .host_wr(host_wr && host_addr[7:4] == 0),
        .host_rd(host_rd && host_addr[7:4] == 0),
        .host_offset(host_addr[3:0]), .host_wdata(host_wdata[19:0]), .host_rdata(lane0_data),
        .gpio_in(gpio_in), .gpio_prev(gpio_prev), .ticks(ticks),
        .gpio_out(lane0_out), .gpio_oe(lane0_oe), .running(running[0])
    );

    pio_lane lane1 (
        .clk(clk), .rst_n(rst_n),
        .host_wr(host_wr && host_addr[7:4] == 1),
        .host_rd(host_rd && host_addr[7:4] == 1),
        .host_offset(host_addr[3:0]), .host_wdata(host_wdata[19:0]), .host_rdata(lane1_data),
        .gpio_in(gpio_in), .gpio_prev(gpio_prev), .ticks(ticks),
        .gpio_out(lane1_out), .gpio_oe(lane1_oe), .running(running[1])
    );
endmodule

`default_nettype wire
