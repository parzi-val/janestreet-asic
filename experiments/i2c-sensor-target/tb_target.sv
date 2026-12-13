`timescale 1ns/1ps
`default_nettype none

`ifndef REACTIVE_TOP
`define REACTIVE_TOP tt_um_js_protocol_emulator
`endif

module tb_target;
    parameter integer CLOCK_HZ = 60_000_000;
    localparam integer HALF_BIT = CLOCK_HZ / 200_000;
    localparam integer SCL = 6, SDA = 7;
    localparam [31:0] SPI_DATA = 32'h81a63cd2;

    reg clk = 0, rst_n = 0;
    always #5 clk = !clk;
    integer cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;
    reg [7:0] ui = 0;
    wire [7:0] uo, out, oe;
    tri1 [7:0] pins;
    bit scl_low = 0, sda_low = 0;
    assign pins[SCL] = scl_low ? 1'b0 : 1'bz;
    assign pins[SDA] = sda_low ? 1'b0 : 1'bz;
    for (genvar pad = 0; pad < 8; pad++) begin : pads
        assign pins[pad] = oe[pad] ? out[pad] : 1'bz;
    end

    `REACTIVE_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(pins), .uio_out(out), .uio_oe(oe)
    );

    bit prior_sda_oe = 0;
    always @(posedge clk) begin
        #1;
        if (rst_n) begin
            if (oe[SCL] !== 1'b0 || (out[SDA] & oe[SDA]) !== 1'b0)
                $fatal(1, "Target drove SCL or drove SDA high");
            if (pins[SCL] && oe[SDA] !== prior_sda_oe)
                $fatal(1, "Target changed SDA drive while SCL was high");
        end
        prior_sda_oe = oe[SDA];
    end

    task automatic beat(input bit first, input [3:0] data, output [3:0] reply);
        bit request;
        @(negedge clk);
        request = !ui[4];
        ui[5] = first;
        ui[3:0] = data;
        repeat (2) @(negedge clk);
        ui[4] = request;
        wait (uo[4] === request);
        #1;
        reply = uo[3:0];
    endtask

    task automatic raw_write_reg(input [7:0] address, input [31:0] value);
        reg [3:0] ignored;
        beat(1, 1, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) beat(0, value[4*i+:4], ignored);
    endtask

    task automatic raw_read_reg(input [7:0] address, output [31:0] value);
        reg [3:0] ignored, nibble;
        beat(1, 0, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) begin
            beat(0, 0, nibble);
            value[4*i+:4] = nibble;
        end
    endtask

    `include "evaluation/demo_host.svh"

    task automatic upload(input string path, input [7:0] base);
        integer file_id, scanned, words;
        reg [31:0] word;
        file_id = $fopen(path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", path);
        write_reg(base + 2, 0);
        words = 0;
        scanned = $fscanf(file_id, "%h", word);
        while (scanned == 1) begin
            write_reg(base + 3, word);
            words++;
            scanned = $fscanf(file_id, "%h", word);
        end
        if (!words || !$feof(file_id)) $fatal(1, "Invalid program %s", path);
        $fclose(file_id);
    endtask

    task automatic start_bus;
        sda_low = 0;
        repeat (HALF_BIT) @(negedge clk);
        scl_low = 0;
        repeat (HALF_BIT) @(negedge clk);
        if (pins[SDA] !== 1'b1) $fatal(1, "Target held SDA before START");
        sda_low = 1;
        repeat (HALF_BIT) @(negedge clk);
        scl_low = 1;
    endtask

    task automatic stop_bus;
        sda_low = 1;
        repeat (HALF_BIT) @(negedge clk);
        scl_low = 0;
        repeat (HALF_BIT) @(negedge clk);
        sda_low = 0;
        repeat (HALF_BIT) @(negedge clk);
        if (pins[SDA] !== 1'b1) $fatal(1, "Target held SDA after STOP");
    endtask

    task automatic bus_bit(input bit drive_low, output bit sampled);
        sda_low = drive_low;
        repeat (HALF_BIT) @(negedge clk);
        scl_low = 0;
        repeat (HALF_BIT / 2) @(negedge clk);
        if (pins[SDA] !== 1'b0 && pins[SDA] !== 1'b1)
            $fatal(1, "Unknown value on SDA");
        sampled = pins[SDA];
        repeat (HALF_BIT - HALF_BIT / 2) @(negedge clk);
        scl_low = 1;
    endtask

    task automatic write_byte(input [7:0] value, output bit acknowledged);
        bit sampled;
        for (integer i = 7; i >= 0; i--) begin
            bus_bit(!value[i], sampled);
            if (oe[SDA] !== 0 || sampled !== value[i])
                $fatal(1, "Target drove a controller data bit");
        end
        bus_bit(0, sampled);
        acknowledged = !sampled;
    endtask

    task automatic read_byte(input bit acknowledge, output [7:0] value);
        bit sampled;
        for (integer i = 7; i >= 0; i--) begin
            bus_bit(0, sampled);
            value[i] = sampled;
        end
        bus_bit(acknowledge, sampled);
        if (oe[SDA] !== 0 || sampled !== !acknowledge)
            $fatal(1, "Target drove the controller ACK slot");
    endtask

    integer scl_edges_during_spi = 0;
    always @(posedge pins[SCL])
        if (pins[3] === 1'b0) scl_edges_during_spi++;

    task automatic run_spi;
        integer last_cycle;
        reg [31:0] status, received;
        fork
            write_reg(8'h00, 1);
            begin
                last_cycle = 0;
                @(negedge pins[3]);
                for (integer i = 31; i >= 0; i--) begin
                    @(posedge pins[0]);
                    #1;
                    if (pins[3] !== 0 || pins[1] !== SPI_DATA[i] || oe[2] !== 0)
                        $fatal(1, "SPI bit %0d failed", i);
                    if (last_cycle && cycle - last_cycle != 12)
                        $fatal(1, "SPI clock gap of %0d cycles", cycle - last_cycle);
                    last_cycle = cycle;
                end
                @(posedge pins[3]);
            end
        join
        if (scl_edges_during_spi == 0) $fatal(1, "SPI burst did not overlap I2C clocks");
        for (integer i = 0; i < 4; i++) begin
            read_reg(8'h05, received);
            if (received[7:0] !== 8'hff) $fatal(1, "SPI receive mismatch");
        end
        read_reg(8'h01, status);
        if (status[3] !== 0 || status[0] !== 0) $fatal(1, "SPI status %08x", status);
    endtask

    string program_path, spi_path;
    bit spi_armed = 0, spi_completed = 0;
    reg [255:0] line;
    reg [7:0] command, argument, data;
    reg [31:0] engine_status;
    bit ack;
    integer fields;
    initial begin
        if (!$value$plusargs("program=%s", program_path) || !$value$plusargs("spi=%s", spi_path))
            $fatal(1, "Set +program and +spi");
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);
        write_reg(8'h20, 32'hc0);
        upload(program_path, 8'h40);
        upload(spi_path, 8'h00);
        for (integer i = 3; i >= 0; i--) write_reg(8'h04, {24'h0, SPI_DATA[8*i+:8]});
        write_reg(8'h40, 1);
        repeat (30) @(negedge clk);
        $display("READY");
        $fflush();
        while ($fgets(line, 32'h8000_0000)) begin
            fields = $sscanf(line, "%s %h", command, argument);
            case (command)
                "S": begin
                    start_bus();
                    $display("OK");
                end
                "P": begin
                    stop_bus();
                    $display("OK");
                end
                "W": begin
                    if (fields != 2) $fatal(1, "W requires a byte");
                    write_byte(argument, ack);
                    $display("%x", ack);
                end
                "R": begin
                    if (fields != 2 || argument > 1) $fatal(1, "R requires an ACK bit");
                    if (spi_armed) begin
                        spi_armed = 0;
                        fork
                            run_spi();
                            read_byte(argument[0], data);
                        join
                        spi_completed = 1;
                    end else read_byte(argument[0], data);
                    $display("%02x", data);
                end
                "B": begin
                    spi_armed = 1;
                    $display("OK");
                end
                "Q": begin
                    read_reg(8'h41, engine_status);
                    if (engine_status[2] !== 0 || engine_status[0] !== 1 || !spi_completed)
                        $fatal(1, "Target status %08x or concurrent SPI missing", engine_status);
                    write_reg(8'h40, 2);
                    if (oe[SDA] !== 0) $fatal(1, "Target drove SDA after host STOP");
                    $display("PASS %0d %0d", CLOCK_HZ, scl_edges_during_spi);
                    $finish;
                end
                default: $fatal(1, "Unexpected simulator command: %s", line);
            endcase
            $fflush();
        end
        $fatal(1, "Simulator commands ended without Q");
    end

    initial begin
        #40_000_000;
        $fatal(1, "I2C simulation timed out");
    end
endmodule

`default_nettype wire
