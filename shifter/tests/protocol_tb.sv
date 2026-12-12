`timescale 1ns/1ps
module protocol_tb;
    reg clk = 0;
    always #5 clk = !clk;

    reg rst_n = 0, host_wr = 0, host_rd = 0;
    reg [7:0] host_addr = 0;
    reg [31:0] host_wdata = 0;
    wire [31:0] host_rdata;
    wire [7:0] gpio_out, gpio_oe;
    tri1 [7:0] pads;
    reg [7:0] input_meta = 0, gpio_in = 0;
    reg miso = 1, uart_push = 0, uart_pin = 1, raw_input = 1;
    reg peer_scl_low = 0, peer_sda_low = 0;

    for (genvar pad = 0; pad < 8; pad++) begin
        assign pads[pad] = gpio_oe[pad] ? gpio_out[pad] : 1'bz;
    end
    assign pads[2] = miso;
    assign pads[1] = uart_push ? uart_pin : (peer_sda_low ? 1'b0 : 1'bz);
    assign pads[0] = peer_scl_low ? 1'b0 : 1'bz;
    assign pads[6] = raw_input;

    always @(posedge clk) begin
        input_meta <= pads;
        gpio_in <= input_meta;
    end

    candidate_core dut (.*);

    reg [8*16-1:0] scenario;
    reg [8*512-1:0] program_path;
    reg [31:0] image [0:31];
    integer mode, spi_half_cycles, uart_half_cycles;
    reg [31:0] scratch;

    task automatic write_reg(input [7:0] address, input [31:0] value);
        @(negedge clk);
        host_addr = address;
        host_wdata = value;
        host_wr = 1;
        @(negedge clk);
        host_wr = 0;
    endtask

    task automatic read_reg(input [7:0] address, output [31:0] value);
        @(negedge clk);
        host_addr = address;
        host_rd = 1;
        #1;
        value = host_rdata;
        @(negedge clk);
        host_rd = 0;
    endtask

    task automatic read_image(input integer words);
        $readmemh(program_path, image, 0, words - 1);
    endtask

    task automatic load_image(input integer words);
        write_reg(8'h02, 0);
        for (int word = 0; word < words; word++)
            write_reg(8'h03, image[word]);
    endtask

    task automatic wait_halt;
        reg [31:0] status;
        read_reg(8'h01, status);
        while (status[0]) read_reg(8'h01, status);
    endtask

    task automatic expect_errors(input [5:0] expected);
        reg [31:0] value;
        read_reg(8'h06, value);
        if (value !== {26'b0, expected})
            $fatal(1, "error flags %h, expected %h", value, expected);
        read_reg(8'h01, value);
        if (value[3] !== (|expected))
            $fatal(1, "common fault bit does not reflect error flags");
    endtask

    task automatic expect_rx(input [7:0] expected);
        reg [31:0] value;
        read_reg(8'h01, value);
        while (!value[2]) read_reg(8'h01, value);
        read_reg(8'h05, value);
        if (value !== {24'b0, expected})
            $fatal(1, "RX FIFO returned %h, expected %h", value, expected);
    endtask

    function automatic [7:0] controller_byte(input integer index);
        controller_byte = 8'h21 + 8'(index * 19);
    endfunction

    function automatic [7:0] peer_byte(input integer index);
        peer_byte = 8'hf3 - 8'(index * 23);
    endfunction

    task automatic spi_peer(input integer words);
        reg [7:0] response, expected;
        time previous_edge;
        @(negedge pads[3]);
        if (pads[0] !== mode[1]) $fatal(1, "incorrect SPI idle polarity");
        previous_edge = 0;
        for (int word = 0; word < words; word++) begin
            expected = controller_byte(word);
            response = peer_byte(word);
            for (int bit_index = 7; bit_index >= 0; bit_index--) begin
                if (!mode[0]) miso = response[bit_index];
                @(pads[0]);
                #1;
                if (pads[0] !== !mode[1] || pads[3] !== 1'b0)
                    $fatal(1, "incorrect SPI leading edge or inactive select");
                if (previous_edge && $time - previous_edge != 10 * spi_half_cycles)
                    $fatal(1, "SPI clock gap across bit or byte boundary");
                previous_edge = $time;
                if (mode[0]) miso = response[bit_index];
                else if (pads[1] !== expected[bit_index])
                    $fatal(1, "SPI MOSI differs at leading sample");
                @(pads[0]);
                #1;
                if (pads[0] !== mode[1] || pads[3] !== 1'b0)
                    $fatal(1, "incorrect SPI trailing edge or inactive select");
                if ($time - previous_edge != 10 * spi_half_cycles)
                    $fatal(1, "SPI clock gap inside bit");
                previous_edge = $time;
                if (mode[0] && pads[1] !== expected[bit_index])
                    $fatal(1, "SPI MOSI differs at trailing sample");
            end
        end
        @(pads[0] or pads[3]);
        #1;
        if (pads[3] !== 1'b1 || pads[0] !== mode[1])
            $fatal(1, "SPI emitted an extra clock");
    endtask

    task automatic spi_case;
        integer words, preload, transmitted;
        read_image(6);
        words = scenario == "stream" ? 12 : 4;
        image[4] = 32'h7000 | (words - 1);
        load_image(6);
        preload = scenario == "underflow" ? 2 : 4;
        for (int word = 0; word < preload; word++)
            write_reg(8'h04, {24'b0, controller_byte(word)});
        transmitted = scenario == "underflow" ? preload : words;
        fork
            spi_peer(transmitted);
            begin
                write_reg(8'h00, 1);
                for (int word = preload; word < words && scenario == "stream"; word++) begin
                    expect_rx(peer_byte(word - preload));
                    write_reg(8'h04, {24'b0, controller_byte(word)});
                end
                wait_halt();
            end
        join

        if (scenario == "overflow") begin
            for (int word = 0; word < preload; word++)
                write_reg(8'h04, {24'b0, controller_byte(word)});
            fork
                spi_peer(1);
                begin
                    write_reg(8'h00, 1);
                    wait_halt();
                end
            join
        end

        for (int word = transmitted - preload; word < transmitted; word++)
            expect_rx(peer_byte(word));
        expect_errors(scenario == "underflow" ? 6'h01 :
                      scenario == "overflow" ? 6'h02 : 6'h00);
        read_reg(8'h01, scratch);
        if (scratch[2]) $fatal(1, "unexpected byte remained in RX FIFO");
    endtask

    task automatic i2c_start;
        @(negedge pads[1]);
        if (pads[0] !== 1'b1) $fatal(1, "expected I2C START while SCL high");
        @(negedge pads[0]);
    endtask

    task automatic i2c_expect_byte(input [7:0] expected);
        reg [7:0] observed;
        for (int bit_index = 7; bit_index >= 0; bit_index--) begin
            @(posedge pads[0]);
            #1;
            observed[bit_index] = pads[1];
            @(negedge pads[0]);
        end
        if (observed !== expected)
            $fatal(1, "I2C saw %h, expected %h", observed, expected);
    endtask

    task automatic i2c_ack(input bit acknowledge);
        peer_sda_low = acknowledge;
        @(posedge pads[0]);
        #1;
        if (pads[1] !== !acknowledge) $fatal(1, "controller did not release SDA for ACK");
        @(negedge pads[0]);
        peer_sda_low = 0;
    endtask

    task automatic i2c_stop;
        @(posedge pads[0]);
        if (pads[1] !== 1'b0) $fatal(1, "expected SDA low at start of I2C STOP");
        @(posedge pads[1]);
        if (pads[0] !== 1'b1) $fatal(1, "expected I2C STOP while SCL high");
    endtask

    task automatic i2c_read_peer(input [6:0] address, input [7:0] register,
                                  input [7:0] response, input integer reject);
        i2c_start();
        if (reject == 0) begin
            peer_scl_low = 1;
            repeat (175) @(posedge clk);
            if (pads[0] !== 1'b0 || gpio_oe[0] !== 1'b0)
                $fatal(1, "expected SCL held low by target after release by controller");
            peer_scl_low <= 0;
        end
        i2c_expect_byte({address, 1'b0});
        i2c_ack(reject != 1);
        if (reject != 1) begin
            i2c_expect_byte(register);
            i2c_ack(reject != 2);
            if (reject != 2) begin
                @(posedge pads[0]);
                #1;
                if (pads[1] !== 1'b1) $fatal(1, "SDA not released before repeated START");
                i2c_start();
                i2c_expect_byte({address, 1'b1});
                i2c_ack(reject != 3);
                if (reject != 3) begin
                    for (int bit_index = 7; bit_index >= 0; bit_index--) begin
                        peer_sda_low = !response[bit_index];
                        @(posedge pads[0]);
                        @(negedge pads[0]);
                    end
                    peer_sda_low = 0;
                    @(posedge pads[0]);
                    #1;
                    if (pads[1] !== 1'b1) $fatal(1, "controller failed to NACK final byte");
                    @(negedge pads[0]);
                end
            end
        end
        i2c_stop();
    endtask

    task automatic i2c_case;
        integer reject;
        reject = 0;
        if ($value$plusargs("reject=%d", reject)) begin end
        read_image(32);
        load_image(32);
        write_reg(8'h04, 32'h57);
        write_reg(8'h04, 32'hba);
        fork
            i2c_read_peer(7'h57, 8'hba, 8'hd6, reject);
            begin
                write_reg(8'h00, 1);
                wait_halt();
            end
        join
        if (reject == 0)
            expect_rx(8'hd6);
        else begin
            read_reg(8'h01, scratch);
            if (scratch[2]) $fatal(1, "NACK should suppress I2C result");
        end
        expect_errors(reject == 0 ? 6'h00 : 6'h04);
        if (gpio_oe != 0) $fatal(1, "I2C failed to release the bus");
    endtask

    task automatic i2c_stop_stalled;
        read_image(32);
        load_image(32);
        write_reg(8'h04, 32'h57);
        write_reg(8'h04, 32'hba);
        write_reg(8'h00, 1);
        i2c_start();
        peer_scl_low = 1;
        repeat (175) @(negedge clk);
        if (gpio_oe[0] !== 1'b0 || pads[0] !== 1'b0)
            $fatal(1, "target has not stretched the released clock");
        write_reg(8'h00, 2);
        wait_halt();
        if (gpio_oe !== 0 || pads[0] !== 1'b0)
            $fatal(1, "STOP must release pins while the peer still owns SCL");
        peer_scl_low = 0;
        #1;
        if (pads[1:0] !== 2'b11) $fatal(1, "released bus did not return high");
        read_reg(8'h07, scratch);
        if (scratch !== 1) $fatal(1, "STOP did not preserve the remaining TX byte");
    endtask

    task automatic raw_peer;
        reg [9:0] transmitted, response;
        time previous_fall;
        previous_fall = 0;
        for (int word = 0; word < 2; word++) begin
            transmitted = {1'b1, controller_byte(word), 1'b0};
            response = {1'b0, peer_byte(word), word == 0};
            for (int cell_index = 9; cell_index >= 0; cell_index--) begin
                @(negedge pads[4]);
                raw_input = response[cell_index];
                if (previous_fall && $time - previous_fall != 110)
                    $fatal(1, "raw 7+4 cycle strobe cadence changed");
                previous_fall = $time;
                #1;
                if (pads[5] !== transmitted[cell_index] || gpio_out[5] !== 1'b0 ||
                    gpio_oe[5] !== !transmitted[cell_index])
                    $fatal(1, "raw data output does not match open-drain frame");
                @(posedge pads[4]);
                if ($time - previous_fall != 40)
                    $fatal(1, "raw active pulse should span four cycles");
            end
        end
    endtask

    task automatic raw_case;
        read_image(7);
        load_image(7);
        write_reg(8'h04, {24'b0, controller_byte(0)});
        write_reg(8'h04, {24'b0, controller_byte(1)});
        fork
            raw_peer();
            begin
                write_reg(8'h00, 1);
                wait_halt();
            end
        join
        expect_rx(peer_byte(0));
        expect_rx(peer_byte(1));
        expect_errors(6'h08);
    endtask

    task automatic uart_observe(input [7:0] expected);
        @(negedge pads[0]);
        #(10 * uart_half_cycles);
        if (pads[0] !== 1'b0) $fatal(1, "UART START too short");
        for (int bit_index = 0; bit_index < 8; bit_index++) begin
            #(20 * uart_half_cycles);
            if (pads[0] !== expected[bit_index])
                $fatal(1, "UART TX bit %d differs", bit_index);
        end
        #(20 * uart_half_cycles);
        if (pads[0] !== 1'b1) $fatal(1, "UART did not send high STOP");
    endtask

    task automatic uart_send(input [7:0] value, input bit good_stop);
        uart_pin = 0;
        #(20 * uart_half_cycles);
        for (int bit_index = 0; bit_index < 8; bit_index++) begin
            uart_pin = value[bit_index];
            #(20 * uart_half_cycles);
        end
        uart_pin = good_stop;
        #(20 * uart_half_cycles);
        uart_pin = 1;
    endtask

    task automatic uart_case;
        read_image(5);
        load_image(5);
        if (scenario == "uart_tx") begin
            write_reg(8'h04, 32'h53);
            write_reg(8'h04, 32'hb9);
            fork
                begin
                    uart_observe(8'h53);
                    uart_observe(8'hb9);
                end
                write_reg(8'h00, 1);
            join
            expect_errors(6'h00);
        end else begin
            uart_push = 1;
            write_reg(8'h00, 1);
            repeat (30) @(negedge clk);
            // A quarter-bit glitch must not enqueue an RX byte.
            uart_pin = 0;
            #(5 * uart_half_cycles);
            uart_pin = 1;
            #(20 * uart_half_cycles);
            uart_send(8'h25, 1);
            uart_send(8'hac, 0);
            expect_rx(8'h25);
            expect_rx(8'hac);
            expect_errors(6'h08);
        end
        write_reg(8'h00, 2);
        if (gpio_oe != 0) $fatal(1, "host STOP failed to release UART output");
    endtask

    initial begin
        if (!$value$plusargs("case=%s", scenario) ||
            !$value$plusargs("program=%s", program_path) ||
            !$value$plusargs("spi-half=%d", spi_half_cycles) ||
            !$value$plusargs("uart-half=%d", uart_half_cycles))
            $fatal(1, "missing test arguments");
        if (!$value$plusargs("mode=%d", mode)) mode = 0;
        repeat (5) @(negedge clk);
        rst_n = 1;
        case (scenario)
            "spi", "stream", "underflow", "overflow": spi_case();
            "i2c": i2c_case();
            "i2c_stop": i2c_stop_stalled();
            "raw": raw_case();
            "uart_tx", "uart_rx": uart_case();
            default: $fatal(1, "unknown case %s", scenario);
        endcase
        $display("PASS %s mode=%d", scenario, mode);
        $finish;
    end

    initial begin
        #2500000;
        $fatal(1, "timeout in %s mode=%d", scenario, mode);
    end
endmodule
