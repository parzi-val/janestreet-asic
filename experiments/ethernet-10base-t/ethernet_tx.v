module ethernet_tx (
    input wire clk,
    input wire rst,
    input wire [7:0] tx_data,
    input wire tx_valid,
    input wire tx_last,
    output wire tx_ready,
    output reg tx_error,
    output reg tx_p,
    output reg tx_n,
    output wire tx_busy
);
    localparam IDLE = 3'd0, PREAMBLE = 3'd1, DATA = 3'd2,
               PAD = 3'd3, FCS = 3'd4, TAIL = 3'd5, GAP = 3'd6;
    reg [2:0] state;
    reg [2:0] phase;
    reg [5:0] bit_index;
    reg [10:0] byte_count;
    reg [9:0] gap_count;
    reg [7:0] held_byte;
    reg held_last;
    reg [31:0] crc;
    reg [31:0] fcs;

    wire last_data_bit = bit_index == 7 && phase == 5;
    assign tx_busy = state != IDLE;
    assign tx_ready = state == IDLE ||
                      (state == DATA && last_data_bit && !held_last && byte_count < 1513);

    // Seven 55 bytes followed by D5, all least significant bit first.
    wire preamble_bit = !bit_index[0] || bit_index == 63;
    wire data_bit = state == DATA ? held_byte[bit_index[2:0]] : 1'b0;
    wire serial_bit = state == PREAMBLE ? preamble_bit :
                      state == FCS ? fcs[0] : data_bit;
    wire positive = phase < 3 ? !serial_bit : serial_bit;

    `include "ethernet_crc32.vh"
    wire [31:0] next_crc = crc32_bit(crc, data_bit);

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            phase <= 0;
            bit_index <= 0;
            byte_count <= 0;
            gap_count <= 0;
            held_byte <= 0;
            held_last <= 0;
            crc <= 32'hffffffff;
            fcs <= 0;
            tx_error <= 0;
            {tx_p, tx_n} <= 2'b00;
        end else begin
            tx_error <= 0;
            case (state)
                PREAMBLE, DATA, PAD, FCS: {tx_p, tx_n} <= {positive, !positive};
                TAIL: {tx_p, tx_n} <= 2'b10;
                default: {tx_p, tx_n} <= 2'b00;
            endcase

            case (state)
                IDLE: if (tx_valid) begin
                    held_byte <= tx_data;
                    held_last <= tx_last;
                    byte_count <= 0;
                    phase <= 0;
                    bit_index <= 0;
                    crc <= 32'hffffffff;
                    state <= PREAMBLE;
                end
                TAIL: begin
                    // Hold the digital pair positive for 300 ns at 60 MHz.
                    if (gap_count == 17) begin
                        gap_count <= 0;
                        state <= GAP;
                    end else begin
                        gap_count <= gap_count + 1'b1;
                    end
                end
                GAP: begin
                    if (gap_count == 575) begin
                        state <= IDLE;
                    end else begin
                        gap_count <= gap_count + 1'b1;
                    end
                end
                default: begin
                    phase <= phase == 5 ? 3'd0 : phase + 1'b1;
                    if (phase == 5) begin
                        bit_index <= bit_index + 1'b1;
                        case (state)
                            PREAMBLE: if (bit_index == 63) state <= DATA;
                            DATA, PAD: begin
                                crc <= next_crc;
                                if (bit_index == 7) begin
                                    bit_index <= 0;
                                    byte_count <= byte_count + 1'b1;
                                    if (state == DATA && !held_last) begin
                                        if (tx_ready && tx_valid) begin
                                            held_byte <= tx_data;
                                            held_last <= tx_last;
                                        end else begin
                                            tx_error <= 1;
                                            gap_count <= 0;
                                            state <= TAIL;
                                        end
                                    end else if (byte_count >= 59) begin
                                        fcs <= ~next_crc;
                                        state <= FCS;
                                    end else begin
                                        state <= PAD;
                                    end
                                end
                            end
                            FCS: begin
                                fcs <= fcs >> 1;
                                if (bit_index == 31) begin
                                    gap_count <= 0;
                                    state <= TAIL;
                                end
                            end
                            default: state <= IDLE;
                        endcase
                    end
                end
            endcase
        end
    end
endmodule
