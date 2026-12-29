module ethernet_rx (
    input wire clk,
    input wire rst,
    input wire rx_p,
    input wire rx_n,
    output reg [7:0] rx_data,
    output reg rx_valid,
    output reg rx_good,
    output reg rx_error
);
    localparam IDLE = 3'd0, FIRST = 3'd1, PREAMBLE = 3'd2,
               DATA = 3'd3, TAIL = 3'd4, DISCARD = 3'd5;
    localparam QUIET = 2'b00, NEGATIVE = 2'b01, POSITIVE = 2'b10;
    reg [2:0] state;
    reg [1:0] pair_sync0, pair_sync1, previous_pair;
    reg [4:0] edge_age;
    reg [5:0] bit_index;
    reg [10:0] byte_count;
    reg [7:0] shift;
    reg [31:0] previous_bytes;
    reg [31:0] crc;

    wire positive = pair_sync1 == POSITIVE;
    wire negative = pair_sync1 == NEGATIVE;
    wire polarity_edge = (positive && previous_pair == NEGATIVE) ||
                         (negative && previous_pair == POSITIVE);
    wire center = polarity_edge && edge_age >= 4 && edge_age <= 6;
    wire expected_preamble = !bit_index[0] || bit_index == 63;
    wire [7:0] next_byte = {positive, shift[7:1]};

    `include "ethernet_crc32.vh"

    always @(posedge clk) begin
        if (rst) begin
            pair_sync0 <= QUIET;
            pair_sync1 <= QUIET;
            previous_pair <= QUIET;
            state <= IDLE;
            edge_age <= 0;
            bit_index <= 0;
            byte_count <= 0;
            shift <= 0;
            previous_bytes <= 0;
            crc <= 32'hffffffff;
            rx_data <= 0;
            rx_valid <= 0;
            rx_good <= 0;
            rx_error <= 0;
        end else begin
            pair_sync0 <= {rx_p, rx_n};
            pair_sync1 <= pair_sync0;
            previous_pair <= pair_sync1;
            rx_valid <= 0;
            rx_good <= 0;
            rx_error <= 0;
            if (edge_age != 31) edge_age <= edge_age + 1'b1;

            case (state)
                IDLE: if (negative) begin
                    edge_age <= 0;
                    state <= FIRST;
                end
                FIRST: begin
                    if (positive) begin
                        edge_age <= 0;
                        bit_index <= 1;
                        state <= PREAMBLE;
                    end else if (!negative || edge_age >= 4) begin
                        rx_error <= 1;
                        state <= pair_sync1 == QUIET ? IDLE : DISCARD;
                    end
                end
                PREAMBLE, DATA: begin
                    if ((!positive && !negative) || (polarity_edge && edge_age == 0)) begin
                        rx_error <= 1;
                        state <= pair_sync1 == QUIET ? IDLE : DISCARD;
                    end else if (center) begin
                        edge_age <= 0;
                        bit_index <= bit_index + 1'b1;
                        if (state == PREAMBLE) begin
                            if (positive != expected_preamble) begin
                                rx_error <= 1;
                                state <= DISCARD;
                            end else if (bit_index == 63) begin
                                byte_count <= 0;
                                previous_bytes <= 0;
                                crc <= 32'hffffffff;
                                state <= DATA;
                            end
                        end else begin
                            shift <= next_byte;
                            crc <= crc32_bit(crc, positive);
                            if (bit_index == 7) begin
                                bit_index <= 0;
                                byte_count <= byte_count + 1'b1;
                                previous_bytes <= {next_byte, previous_bytes[31:8]};
                                if (byte_count == 1518) begin
                                    rx_error <= 1;
                                    state <= DISCARD;
                                end else if (byte_count >= 4) begin
                                    rx_data <= previous_bytes[7:0];
                                    rx_valid <= 1;
                                end
                            end
                        end
                    end else if (edge_age == 6) begin
                        if (state == DATA && positive && bit_index == 0 && byte_count >= 64 &&
                            crc == 32'hdebb20e3) begin
                            state <= TAIL;
                        end else begin
                            rx_error <= 1;
                            state <= DISCARD;
                        end
                    end
                end
                TAIL: begin
                    if (pair_sync1 == QUIET) begin
                        if (edge_age >= 14) rx_good <= 1;
                        else rx_error <= 1;
                        state <= IDLE;
                    end else if (!positive || edge_age == 31) begin
                        rx_error <= 1;
                        state <= DISCARD;
                    end
                end
                DISCARD: if (pair_sync1 == QUIET) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
