`default_nettype none

// The two modes share a clock. Changing mode resets the inactive parser.
module dual_receiver #(
    parameter SHARED_CRC = 1
) (
    input  wire        clk, rst_n, ethernet_mode,
    input  wire        usb_wr,
    input  wire [7:0]  usb_addr,
    input  wire [31:0] usb_data,
    output wire [31:0] usb_result,
    output wire        usb_running,
    input  wire [1:0]  usb_pins,
    output wire [1:0]  usb_out, usb_oe,
    input  wire        ethernet_rx_p, ethernet_rx_n,
    output wire [7:0]  ethernet_data,
    output wire        ethernet_valid, ethernet_good, ethernet_error
);
    wire usb_rst_n = rst_n && !ethernet_mode;
    wire ethernet_rst = !rst_n || !ethernet_mode;
    wire [7:0] gpio_in = {6'b0, usb_pins};
    wire [7:0] gpio_out, gpio_oe;

    assign usb_out = gpio_out[1:0];
    assign usb_oe = gpio_oe[1:0];

    generate
        if (SHARED_CRC) begin : shared_crc
            wire usb_seed, usb_step, usb_bit;
            wire ethernet_seed, ethernet_step, ethernet_bit;
            reg [31:0] crc;

            `include "ethernet_crc32.vh"

            wire [31:0] ethernet_next = crc32_bit(crc, ethernet_bit);
            wire usb_feedback = !ethernet_mode && (crc[0] ^ usb_bit);
            // Ethernet has no taps in the low five bits. Select whether
            // bit five shifts into the low state or the USB taps feed back.
            wire [4:0] low_next = {ethernet_mode && crc[5], crc[4:1]} ^
                                  (usb_feedback ? 5'h14 : 5'h00);
            wire low_seed = ethernet_mode ? ethernet_seed : usb_seed;
            wire low_step = ethernet_mode ? ethernet_step : usb_step;

            always @(posedge clk) begin
                if (ethernet_seed) crc[31:5] <= 27'h7ffffff;
                else if (ethernet_step) crc[31:5] <= ethernet_next[31:5];

                if (low_seed) crc[4:0] <= 5'h1f;
                else if (low_step) crc[4:0] <= low_next;
            end

            usb_in_nak_core usb (
                .clk(clk), .rst_n(usb_rst_n), .wr(usb_wr), .addr(usb_addr),
                .data(usb_data), .result(usb_result), .running(usb_running),
                .gpio_in(gpio_in), .gpio_out(gpio_out), .gpio_oe(gpio_oe),
                .crc(crc[4:0]), .crc_seed(usb_seed), .crc_step(usb_step), .crc_bit(usb_bit)
            );

            ethernet_rx_core ethernet (
                .clk(clk), .rst(ethernet_rst), .rx_p(ethernet_rx_p), .rx_n(ethernet_rx_n),
                .rx_data(ethernet_data), .rx_valid(ethernet_valid), .rx_good(ethernet_good),
                .rx_error(ethernet_error), .crc(crc), .crc_seed(ethernet_seed),
                .crc_step(ethernet_step), .crc_bit(ethernet_bit)
            );
        end else begin : independent_crc
            usb_in_nak usb (
                .clk(clk), .rst_n(usb_rst_n), .wr(usb_wr), .addr(usb_addr),
                .data(usb_data), .result(usb_result), .running(usb_running),
                .gpio_in(gpio_in), .gpio_out(gpio_out), .gpio_oe(gpio_oe)
            );

            ethernet_rx ethernet (
                .clk(clk), .rst(ethernet_rst), .rx_p(ethernet_rx_p), .rx_n(ethernet_rx_n),
                .rx_data(ethernet_data), .rx_valid(ethernet_valid), .rx_good(ethernet_good),
                .rx_error(ethernet_error)
            );
        end
    endgenerate
endmodule

`default_nettype wire
