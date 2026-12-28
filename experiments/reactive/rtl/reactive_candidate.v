`default_nettype none

module reactive_candidate (
    input wire clk, rst_n,
    input wire host_wr, host_rd,
    input wire [7:0] host_addr,
    input wire [31:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
    output wire [7:0] gpio_out, gpio_oe
);
    reg [7:0] reactive_pins;
    wire [31:0] stream_data, reaction_data;
    wire [7:0] stream_out, stream_oe, reaction_out, reaction_oe;
    wire reaction_running;
    wire stream_access = host_addr[7:4] == 0;
    wire reaction_access = host_addr[7:4] == 4;
    // Query the shifter's public status when changing ownership.
    wire [7:0] stream_address = host_addr == 8'h20 ? 8'h01 : host_addr;

    assign gpio_out = (stream_out & ~reactive_pins) | (reaction_out & reactive_pins);
    assign gpio_oe = (stream_oe & ~reactive_pins) | (reaction_oe & reactive_pins);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            reactive_pins <= 0;
        else if (host_wr && host_addr == 8'h20 && !stream_data[0] && !reaction_running)
            reactive_pins <= host_wdata[7:0];
    end

    always @* begin
        host_rdata = 0;
        if (stream_access)
            host_rdata = stream_data;
        else if (reaction_access)
            host_rdata = reaction_data;
        else if (host_addr == 8'h20)
            host_rdata = {24'h0, reactive_pins};
    end

    candidate_core streaming (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr && stream_access),
        .host_rd(host_rd && stream_access), .host_addr(stream_address), .host_wdata(host_wdata),
        .host_rdata(stream_data), .gpio_in(gpio_in), .gpio_out(stream_out), .gpio_oe(stream_oe), .busy()
    );

    reactive_engine reaction (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr && reaction_access),
        .host_rd(host_rd && reaction_access), .host_addr(host_addr[3:0]), .host_wdata(host_wdata),
        .host_rdata(reaction_data), .gpio_in(gpio_in), .gpio_out(reaction_out),
        .gpio_oe(reaction_oe), .running(reaction_running)
    );
endmodule

`default_nettype wire
