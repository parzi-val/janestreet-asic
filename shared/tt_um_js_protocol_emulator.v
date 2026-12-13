`default_nettype none

module tt_um_js_protocol_emulator (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    localparam [1:0] IDLE = 2'd0, ADDRESS_LO = 2'd1,
                     ADDRESS_HI = 2'd2, DATA = 2'd3;
`ifdef TT_HOST_BYTE_FRAMES
    localparam BYTE_FRAMES = 1'b1;
`else
    localparam BYTE_FRAMES = 1'b0;
`endif

    wire selected = ena && rst_n;
    (* async_reg = "true" *) reg [1:0] reset_release;
    wire active = reset_release[1];
    (* async_reg = "true" *) reg [5:0] host_meta, host_sync;
    (* async_reg = "true" *) reg [7:0] gpio_meta, gpio_sync;

    reg [1:0] phase;
    reg [3:0] reply;
    reg ack, write_mode, byte_frame;
    reg [7:0] address;
    reg [2:0] nibble_index;
    reg [27:0] write_shift, read_shift;

    wire frame_start = host_sync[5];
    wire request = host_sync[4];
    wire [3:0] nibble = host_sync[3:0];
    wire byte_request = BYTE_FRAMES && nibble[3:1] == 3'b001;
    wire valid_opcode = nibble <= 4'h1 || byte_request;
    wire accept = active && request != ack;
    wire data_beat = accept && !frame_start && phase == DATA;
    wire [2:0] last_nibble = byte_frame ? 3'd1 : 3'd7;
    wire host_wr = data_beat && write_mode && nibble_index == last_nibble;
    wire host_rd = data_beat && !write_mode && nibble_index == 3'd0;
    wire [31:0] host_wdata = byte_frame ? {24'b0, nibble, write_shift[27:24]} :
                             {nibble, write_shift};
    wire [31:0] read_data;
    wire [7:0] core_gpio_oe;

    assign uo_out = selected && active ? {3'b000, ack, reply} : 8'h00;
    assign uio_oe = selected && active ? core_gpio_oe : 8'h00;

    candidate_core core (
        .clk(clk), .rst_n(active),
        .host_wr(host_wr), .host_rd(host_rd), .host_addr(address),
        .host_wdata(host_wdata), .host_rdata(read_data),
        .gpio_in(gpio_sync), .gpio_out(uio_out), .gpio_oe(core_gpio_oe)
    );

    always @(posedge clk or negedge selected) begin
        if (!selected)
            reset_release <= 2'b00;
        else
            reset_release <= {reset_release[0], 1'b1};
    end

    always @(posedge clk) begin
        if (!active) begin
            host_meta <= 6'h00;
            host_sync <= 6'h00;
            gpio_meta <= 8'h00;
            gpio_sync <= 8'h00;
            phase <= IDLE;
            reply <= 4'h0;
            ack <= 1'b0;
            write_mode <= 1'b0;
            byte_frame <= 1'b0;
            address <= 8'h00;
            nibble_index <= 3'd0;
            write_shift <= 28'h0;
            read_shift <= 28'h0;
        end else begin
            host_meta <= ui_in[5:0];
            host_sync <= host_meta;
            gpio_meta <= uio_in;
            gpio_sync <= gpio_meta;

            if (accept) begin
                ack <= request;
                if (frame_start) begin
                    write_mode <= nibble[0];
                    byte_frame <= byte_request;
                    phase <= valid_opcode ? ADDRESS_LO : IDLE;
                    reply <= 4'h0;
                end else begin
                    case (phase)
                        ADDRESS_LO: begin
                            address[3:0] <= nibble;
                            phase <= ADDRESS_HI;
                        end
                        ADDRESS_HI: begin
                            address[7:4] <= nibble;
                            phase <= DATA;
                            nibble_index <= 3'd0;
                        end
                        DATA: begin
                            if (write_mode) begin
                                write_shift <= {nibble, write_shift[27:4]};
                            end else if (nibble_index == 3'd0) begin
                                reply <= read_data[3:0];
                                read_shift <= read_data[31:4];
                            end else begin
                                reply <= read_shift[3:0];
                                read_shift <= {4'h0, read_shift[27:4]};
                            end
                            nibble_index <= nibble_index + 1'b1;
                            if (nibble_index == last_nibble)
                                phase <= IDLE;
                        end
                        default: begin end
                    endcase
                end
            end
        end
    end
endmodule

`default_nettype wire
