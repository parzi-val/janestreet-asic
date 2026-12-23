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

`ifdef TT_HOST_FIFO_EXCHANGE
    localparam FIFO_EXCHANGE = BYTE_FRAMES;
`else
    localparam FIFO_EXCHANGE = 1'b0;
`endif

    wire selected = ena && rst_n;
    (* async_reg = "true" *) reg [1:0] reset_release;
    wire active = reset_release[1];
    (* async_reg = "true" *) reg [5:0] host_meta, host_sync;
    (* async_reg = "true" *) reg [7:0] gpio_meta, gpio_sync;

    reg [1:0] phase;
    reg [3:0] reply;
    reg ack, write_mode, byte_frame;
    reg exchange, exchange_ready;
    reg [7:0] address;
    reg [2:0] nibble_index;
    reg [27:0] write_shift, read_shift;

    wire frame_start = host_sync[5];
    wire request = host_sync[4];
    wire [3:0] nibble = host_sync[3:0];
    wire byte_request = BYTE_FRAMES && nibble[3:1] == 3'b001;
    wire exchange_request = FIFO_EXCHANGE && nibble[3:1] == 3'b010;
    wire valid_opcode = nibble <= 4'h1 || byte_request;
    wire accept = active && request != ack;
    wire data_beat = accept && !frame_start && phase == DATA;
    wire [2:0] last_nibble = byte_frame ? 3'd1 : 3'd7;
    wire commit_exchange = exchange && exchange_ready && nibble_index == 1;
    wire host_wr = data_beat && (commit_exchange ||
                                (!exchange && write_mode && nibble_index == last_nibble));
    wire host_rd = data_beat && (commit_exchange ||
                                (!exchange && !write_mode && nibble_index == 0));
    wire [31:0] host_wdata = byte_frame ? {24'b0, nibble, write_shift[27:24]} :
                             {nibble, write_shift};
    wire [31:0] read_data;
    // Resident status register 6 gives RX count in [5:3] and TX count in [2:0].
    wire can_exchange = read_data[5:3] != 0 && read_data[2:0] < 4;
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

    // Reset the counter flops directly. Factoring synchronous clear into the
    // bit-zero toggle feedback can preserve X in a mapped four-state simulation.
    always @(posedge clk or negedge active) begin
        if (!active)
            nibble_index <= 0;
        else if (accept && !frame_start && phase == ADDRESS_HI)
            nibble_index <= 0;
        else if (data_beat)
            nibble_index <= nibble_index + 1'b1;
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
            exchange <= 0;
            exchange_ready <= 0;
            address <= 8'h00;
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
                    byte_frame <= byte_request || exchange_request;
                    exchange <= exchange_request;
                    exchange_ready <= 0;
                    if (exchange_request) begin
                        address <= {3'b0, nibble[0], 4'h6};
                        phase <= ADDRESS_HI; // Skip the address and return readiness.
                    end else begin
                        phase <= valid_opcode ? ADDRESS_LO : IDLE;
                    end
                    reply <= 4'h0;
                end else begin
                    case (phase)
                        ADDRESS_LO: begin
                            address[3:0] <= nibble;
                            phase <= ADDRESS_HI;
                        end
                        ADDRESS_HI: begin
                            if (exchange) begin
                                reply <= {3'b0, can_exchange};
                                exchange_ready <= can_exchange;
                                address[0] <= 1; // Peek at RX register 7.
                            end else begin
                                address[7:4] <= nibble;
                            end
                            phase <= DATA;
                        end
                        DATA: begin
                            // The first exchange beat only peeks. The final beat
                            // pops and pushes together, so a new START can cancel.
                            if (write_mode || exchange)
                                write_shift <= {nibble, write_shift[27:4]};
                            if (!write_mode || exchange) begin
                                if (nibble_index == 0) begin
                                    reply <= read_data[3:0];
                                    read_shift <= read_data[31:4];
                                end else begin
                                    reply <= read_shift[3:0];
                                    read_shift <= {4'h0, read_shift[27:4]};
                                end
                            end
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
