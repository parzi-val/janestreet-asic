`timescale 1ps/1ps
`default_nettype none

`ifndef REACTIVE_TOP
`define REACTIVE_TOP tt_um_js_protocol_emulator
`endif

module tb_ethernet_host;
    localparam HALF_CLOCK = 8333, HALF_SYMBOL = 6 * HALF_CLOCK;
    localparam [7:0] MODE = 8'h38, CONTROL = 8'h40, STATUS = 8'h41,
                     LENGTH = 8'h42, PACKET = 8'h43;
    reg clk = 0;
    always #HALF_CLOCK clk = !clk;

    reg rst_n = 0;
    reg [7:0] ui = 0;
    wire [7:0] uo, out, oe;
    tri [7:0] pins;
    reg [1:0] peer = 0;
    assign pins[2] = peer[1];
    assign pins[3] = peer[0];
    for (genvar i=0; i<8; i++) begin
        assign pins[i] = oe[i] ? out[i] : 1'bz;
        pulldown(pins[i]);
    end

    `REACTIVE_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(pins), .uio_out(out), .uio_oe(oe)
    );

    task automatic beat(input bit start, input [3:0] data, output [3:0] response);
        bit request;
        @(negedge clk);
        request = !ui[4];
        ui[5] = start;
        ui[3:0] = data;
        repeat (2) @(negedge clk);
        ui[4] = request;
        wait (uo[4] === request);
        #1;
        response = uo[3:0];
    endtask

    task automatic write_reg(input [7:0] address, input [31:0] data);
        reg [3:0] unused;
        beat(1, 1, unused);
        beat(0, address[3:0], unused);
        beat(0, address[7:4], unused);
        for (integer j=0; j<8; j++) beat(0, data[4*j+:4], unused);
    endtask

    task automatic read_reg(input [7:0] address, output [31:0] data);
        reg [3:0] unused, nibble;
        beat(1, 0, unused);
        beat(0, address[3:0], unused);
        beat(0, address[7:4], unused);
        for (integer j=0; j<8; j++) begin
            beat(0, 0, nibble);
            data[4*j+:4] = nibble;
        end
    endtask

    task automatic expect_reg(input [7:0] address, input [31:0] expected);
        reg [31:0] actual;
        read_reg(address, actual);
        if (actual !== expected)
            $fatal(1, "Register 0x%02h expected %h, got %h", address, expected, actual);
    endtask

    reg [7:0] short_vector [0:71];
    reg [7:0] odd_vector [0:522];
    reg [7:0] full_vector [0:523];
    reg [7:0] overflow_vector [0:524];

    function automatic [7:0] frame_byte(input integer length, input integer index);
        case (length)
            60: frame_byte = short_vector[index];
            511: frame_byte = odd_vector[index];
            512: frame_byte = full_vector[index];
            513: frame_byte = overflow_vector[index];
            default: frame_byte = 8'hxx;
        endcase
    endfunction

    task automatic load_tx(input integer length, input integer wire_length);
        reg [7:0] low_byte, high_byte;
        for (integer j=0; j<length; j+=2) begin
            low_byte = frame_byte(wire_length, j+8);
            high_byte = j+1 == length ? 8'h55 : frame_byte(wire_length, j+9);
            write_reg(PACKET, {16'b0, high_byte, low_byte});
        end
    endtask

    task automatic check_tx(input integer length);
        reg [7:0] octet;
        bit symbol;
        wait ({pins[0], pins[1]} == 2'b01);
        for (integer j=0; j<length+12; j++) begin
            octet = frame_byte(length, j);
            for (integer k=0; k<8; k++) begin
                for (integer phase=0; phase<6; phase++) begin
                    @(negedge clk);
                    symbol = phase < 3 ? !octet[k] : octet[k];
                    if ({pins[0], pins[1]} !== {symbol, !symbol} || oe !== 8'h03)
                        $fatal(1, "TX mismatch at byte %0d bit %0d clock %0d", j, k, phase);
                end
            end
        end
        repeat (18) begin
            @(negedge clk);
            if ({pins[0], pins[1]} !== 2'b10 || oe !== 8'h03) $fatal(1, "TX tail");
        end
        repeat (576) begin
            @(negedge clk);
            if ({pins[0], pins[1]} !== 2'b00) $fatal(1, "TX gap");
        end
        @(negedge clk);
        if (oe !== 0) $fatal(1, "TX pins did not release");
    endtask

    task automatic drive_rx(input integer length, input bit corrupt);
        reg [7:0] octet;
        @(negedge clk);
        #3001;
        for (integer j=0; j<length+12; j++) begin
            octet = frame_byte(length, j);
            if (corrupt && j == 18) octet ^= 8'h01;
            for (integer k=0; k<8; k++) begin
                peer = {!octet[k], octet[k]};
                #(HALF_SYMBOL);
                peer = {octet[k], !octet[k]};
                #(HALF_SYMBOL);
            end
        end
        peer = 2'b10;
        #(6*HALF_SYMBOL);
        peer = 0;
        repeat (20) @(negedge clk);
    endtask

    task automatic read_packet(input integer length);
        reg [7:0] low_byte, high_byte;
        expect_reg(LENGTH, length);
        for (integer j=0; j<length; j+=2) begin
            low_byte = frame_byte(length, j+8);
            high_byte = j+1 == length ? 8'b0 : frame_byte(length, j+9);
            expect_reg(PACKET, {16'b0, high_byte, low_byte});
        end
        expect_reg(PACKET, 0);
    endtask

    always @(negedge clk)
        if (rst_n && (oe & 8'hfc) !== 0) $fatal(1, "Unexpected output enable %h", oe);

    initial begin
        #20_000_000_000;
        $fatal(1, "Ethernet host pin test timed out");
    end

    initial begin
        $readmemh("short.hex", short_vector);
        $readmemh("odd.hex", odd_vector);
        $readmemh("full.hex", full_vector);
        $readmemh("overflow.hex", overflow_vector);
        repeat (5) @(negedge clk);
        rst_n = 1;
        repeat (8) @(negedge clk);
        expect_reg(MODE, 0);
        write_reg(MODE, 4);
        expect_reg(MODE, 4);

        write_reg(CONTROL, (1 << 16) | 2);
        expect_reg(STATUS, 8);
        load_tx(33, 60);
        fork
            check_tx(60);
            begin
                write_reg(CONTROL, (33 << 16) | 2);
                expect_reg(STATUS, 3);
                write_reg(MODE, 3);
                expect_reg(MODE, 4);
            end
        join
        expect_reg(STATUS, 0);

        load_tx(512, 512);
        fork
            check_tx(512);
            write_reg(CONTROL, (512 << 16) | 2);
        join
        expect_reg(STATUS, 0);

        write_reg(CONTROL, 1);
        drive_rx(60, 1);
        expect_reg(STATUS, 9);
        expect_reg(LENGTH, 0);
        drive_rx(513, 0);
        expect_reg(STATUS, 9);
        expect_reg(PACKET, 0);
        drive_rx(511, 0);
        expect_reg(STATUS, 13);
        read_packet(511);
        write_reg(MODE, 2);
        expect_reg(MODE, 4);
        write_reg(CONTROL, 3);
        expect_reg(STATUS, 0);
        if (oe !== 0) $fatal(1, "STOP failed to release TX pins");

        write_reg(CONTROL, 1);
        drive_rx(512, 0);
        expect_reg(STATUS, 5);
        read_packet(512);
        write_reg(CONTROL, 3);
        write_reg(MODE, 2);
        expect_reg(MODE, 2);
        write_reg(MODE, 3);
        expect_reg(MODE, 3);
        write_reg(MODE, 0);
        expect_reg(MODE, 0);
        $display("PASS combined Ethernet host pins: padded and maximum TX; corrupt, oversize, odd and maximum RX; mode ownership");
        $finish;
    end
endmodule

`default_nettype wire
