`default_nettype none

// Low-speed USB IN tokens on D- = GPIO0, D+ = GPIO1 at a 60 MHz core clock.
module usb_in_nak (
    input  wire        clk, rst_n, wr,
    input  wire [7:0]  addr,
    input  wire [31:0] data,
    output wire [31:0] result,
    output wire        running,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe
);
    wire crc_seed, crc_step, crc_bit;
    reg [4:0] crc;

    always @(posedge clk) begin
        if (crc_seed) crc <= 5'h1f;
        else if (crc_step)
            crc <= (crc >> 1) ^ ((crc[0] ^ crc_bit) ? 5'h14 : 5'h00);
    end

    usb_in_nak_core core (
        .clk(clk), .rst_n(rst_n), .wr(wr), .addr(addr), .data(data), .result(result),
        .running(running), .gpio_in(gpio_in), .gpio_out(gpio_out), .gpio_oe(gpio_oe),
        .crc(crc), .crc_seed(crc_seed), .crc_step(crc_step), .crc_bit(crc_bit)
    );
endmodule

module usb_in_nak_core (
    input  wire        clk, rst_n, wr,
    input  wire [7:0]  addr,
    input  wire [31:0] data,
    output wire [31:0] result,
    output reg         running,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe,
    input  wire [4:0]  crc,
    output wire        crc_seed, crc_step, crc_bit
);
    localparam [1:0] J = 2'b01, K = 2'b10, SE0 = 2'b00;
    localparam [1:0] SYNC = 0, TOKEN = 1, DISCARD = 2;
    localparam [15:0] NAK_SYMBOLS = 16'b1010101100111001;
    reg [10:0] address_endpoint;
    reg [15:0] replies, rejected;
    reg [1:0] state, previous;
    reg [4:0] count;
    reg [2:0] ones;
    reg [23:0] token;
    reg waiting, driving;
    reg [6:0] timer;
    reg [4:0] symbol_index;
    wire stop = wr && addr == 8'h40 && data[1];
    wire start = wr && addr == 8'h40 && data[0] && !data[1] && !running;
    wire [1:0] symbol;
    wire sample, frame_end, frame_error;
    wire bit_value = symbol == previous;
    wire valid_token = state == TOKEN && count == 24 && ones != 6 &&
                       token[7:0] == 8'h69 && token[23:19] == ~crc;
    wire [1:0] drive_symbol = symbol_index < 16 ? (NAK_SYMBOLS[15-symbol_index] ? K : J) :
                             symbol_index == 18 ? J : SE0;

    assign crc_seed = !running || stop || frame_end || frame_error;
    assign crc_step = sample && state == TOKEN && ones != 6 && count >= 8 && count < 19;
    assign crc_bit = bit_value;

    assign gpio_oe = driving ? 8'h03 : 8'h00;
    assign gpio_out = {6'b0, drive_symbol};
    assign result = addr == 8'h41 ? {30'b0, waiting || driving, running} :
                    addr == 8'h42 ? {21'b0, address_endpoint} :
                    addr == 8'h45 ? {rejected, replies} : 32'b0;

    edge_sampler sampler (
        .clk(clk), .rst_n(rst_n), .enabled(running && !waiting && !driving),
        .align_transitions(1'b1), .pins(gpio_in[1:0]), .idle_positive(1'b1),
        .symbol_clocks(8'd40), .delimiter_min(8'd40), .delimiter_max(8'd120),
        .symbol(symbol), .symbol_valid(sample), .frame_end(frame_end),
        .frame_error(frame_error), .delimiter_clocks()
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running <= 0;
            address_endpoint <= 0;
        end else begin
            if (stop) running <= 0;
            if (start) running <= 1;
            if (!running && wr && addr == 8'h42) address_endpoint <= data[10:0];
        end
    end

    always @(posedge clk) begin
        if (!running || stop) begin
            state <= SYNC;
            count <= 0;
            previous <= J;
            ones <= 0;
            token <= 0;
        end else if (frame_end || frame_error) begin
            state <= SYNC;
            count <= 0;
        end else if (sample) begin
            case (state)
                SYNC: begin
                    if (symbol != (count[0] && count != 7 ? J : K))
                        state <= DISCARD;
                    else if (count == 7) begin
                        state <= TOKEN;
                        previous <= K;
                        ones <= 1;
                        count <= 0;
                    end else count <= count + 1'b1;
                end
                TOKEN: begin
                    previous <= symbol;
                    if (ones == 6) begin
                        if (bit_value) state <= DISCARD;
                        ones <= 0;
                    end else if (count == 24) state <= DISCARD;
                    else begin
                        token <= {bit_value, token[23:1]};
                        ones <= bit_value ? ones + 1'b1 : 0;
                        count <= count + 1'b1;
                    end
                end
                default: begin end
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            waiting <= 0;
            driving <= 0;
            timer <= 0;
            symbol_index <= 0;
            replies <= 0;
            rejected <= 0;
        end else if (stop || !running) begin
            waiting <= 0;
            driving <= 0;
            if (start) begin
                replies <= 0;
                rejected <= 0;
            end
        end else if (driving) begin
            if (timer != 0) timer <= timer - 1'b1;
            else if (symbol_index == 18) begin
                driving <= 0;
                if (!(&replies)) replies <= replies + 1'b1;
            end else begin
                symbol_index <= symbol_index + 1'b1;
                timer <= 39;
            end
        end else if (waiting) begin
            if (gpio_in[1:0] != J) waiting <= 0;
            else if (timer != 0) timer <= timer - 1'b1;
            else begin
                waiting <= 0;
                driving <= 1;
                symbol_index <= 0;
                timer <= 39;
            end
        end else if (frame_end || frame_error) begin
            if (frame_end && valid_token) begin
                if (token[18:8] == address_endpoint) begin
                    waiting <= 1;
                    timer <= 83;
                end
            end else if (!(&rejected)) rejected <= rejected + 1'b1;
        end
    end
endmodule

`default_nettype wire
