`timescale 1ns/1ps
module protocols_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;
    reg host_wr = 0, host_rd = 0;
    reg [7:0] host_addr = 0;
    reg [31:0] host_wdata = 0;
    wire [31:0] host_rdata;
    wire [7:0] gpio_out, gpio_oe;
    reg [7:0] gpio_sync1 = 8'hff, gpio_sync2 = 8'hff;
    reg uart_rx = 1, spi_miso = 0;
    reg slave_scl_low = 0, slave_sda_low = 0;

    integer scenario, mode, bit_clocks, clock_mhz;
    integer word_count, word_idx;
    reg [1023:0] image_path;
    reg [31:0] program_image [0:127];

    wire scl = !((gpio_oe[0] && !gpio_out[0]) || slave_scl_low);
    wire sda = !((gpio_oe[1] && !gpio_out[1]) || slave_sda_low);
    wire serial_tx = gpio_oe[0] ? gpio_out[0] : 1'b1;
    wire [7:0] gpio_pads = scenario >= 3 ? {6'b111111, sda, scl} :
                          {5'b11111, spi_miso, uart_rx, 1'b1};

    candidate_core dut (
        .clk(clk), .rst_n(rst_n), .host_wr(host_wr), .host_rd(host_rd),
        .host_addr(host_addr), .host_wdata(host_wdata), .host_rdata(host_rdata),
        .gpio_in(gpio_sync2), .gpio_out(gpio_out), .gpio_oe(gpio_oe)
    );

    always @(posedge clk) begin
        gpio_sync1 <= gpio_pads;
        gpio_sync2 <= gpio_sync1;
        if (rst_n && scenario >= 3 && (gpio_out[1:0] & gpio_oe[1:0]))
            $fatal(1, "I2C pad driven high");
    end

    task host_write(input [7:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            host_wr = 1;
            host_addr = addr;
            host_wdata = data;
            @(negedge clk);
            host_wr = 0;
        end
    endtask

    task check_rx(input [7:0] expected);
        begin
            @(negedge clk);
            host_addr = 1;
            #1;
            while (!host_rdata[2]) begin
                if (host_rdata[3]) $fatal(1, "fault while waiting for RX");
                @(negedge clk);
                #1;
            end
            host_addr = 5;
            host_rd = 1;
            #1;
            if (host_rdata !== {24'b0, expected})
                $fatal(1, "RX expected %02x, got %02x", expected, host_rdata);
            @(negedge clk);
            host_rd = 0;
        end
    endtask

    task expect_uart(input [7:0] expected);
        integer bit_idx;
        reg [7:0] data;
        begin
            @(negedge serial_tx);
            repeat (bit_clocks / 2) @(negedge clk);
            if (serial_tx !== 0) $fatal(1, "short UART start bit");
            for (bit_idx = 0; bit_idx < 8; bit_idx = bit_idx + 1) begin
                repeat (bit_clocks) @(negedge clk);
                data[bit_idx] = serial_tx;
            end
            repeat (bit_clocks) @(negedge clk);
            if (data !== expected || serial_tx !== 1)
                $fatal(1, "TX expected %02x/stop, got %02x/%b", expected, data, serial_tx);
        end
    endtask

    task send_uart(input [7:0] data, input good_stop);
        integer bit_idx;
        begin
            @(negedge clk);
            uart_rx = 0;
            repeat (bit_clocks) @(negedge clk);
            for (bit_idx = 0; bit_idx < 8; bit_idx = bit_idx + 1) begin
                uart_rx = data[bit_idx];
                repeat (bit_clocks) @(negedge clk);
            end
            uart_rx = good_stop;
            repeat (bit_clocks) @(negedge clk);
            uart_rx = 1;
        end
    endtask

    task uart_tx_test;
        begin
            host_write(4, 8'ha5);
            host_write(4, 8'h18);
            fork
                host_write(0, 1);
                begin
                    expect_uart(8'ha5);
                    expect_uart(8'h18);
                end
            join
        end
    endtask

    task uart_rx_test;
        begin
            host_write(0, 1);
            // A short low pulse must fail the start-bit midpoint check.
            uart_rx = 0;
            repeat (11) @(negedge clk);
            uart_rx = 1;
            repeat (bit_clocks) @(negedge clk);
            fork
                begin
                    send_uart(8'h96, 1);
                    send_uart(8'h3c, 1);
                    send_uart(8'h00, 0);
                end
                begin
                    check_rx(8'h96);
                    check_rx(8'h3c);
                end
            join
            host_addr = 1;
            #1;
            if (host_rdata[3:0] !== 4'hA)
                $fatal(1, "UART invalid stop status %02x", host_rdata);
        end
    endtask

    function [7:0] spi_tx_word(input integer index);
        case (index)
            0: spi_tx_word = 8'h93;
            1: spi_tx_word = 8'h65;
            2: spi_tx_word = 8'ha5;
            default: spi_tx_word = 8'h31;
        endcase
    endfunction

    function [7:0] spi_rx_word(input integer index);
        case (index)
            0: spi_rx_word = 8'hde;
            1: spi_rx_word = 8'h89;
            2: spi_rx_word = 8'h42;
            default: spi_rx_word = 8'hbc;
        endcase
    endfunction

    task spi_slave;
        integer byte_idx, bit_idx;
        reg [7:0] incoming, outgoing;
        time leading_at, trailing_at;
        begin
            wait (gpio_oe[3] && gpio_out[3] == 0);
            if (gpio_out[0] !== mode[1]) $fatal(1, "incorrect SPI idle polarity");
            for (byte_idx = 0; byte_idx < 4; byte_idx = byte_idx + 1) begin
                outgoing = spi_rx_word(byte_idx);
                for (bit_idx = 7; bit_idx >= 0; bit_idx = bit_idx - 1) begin
                    if (!mode[0]) spi_miso = outgoing[bit_idx];
                    @(gpio_out[0]);
                    leading_at = $time;
                    if (gpio_out[0] === mode[1] || gpio_out[3] !== 0)
                        $fatal(1, "invalid SPI leading edge");
                    if ((byte_idx != 0 || bit_idx != 7) && leading_at - trailing_at != 60)
                        $fatal(1, "SPI low/idle half-cycle %0t", leading_at - trailing_at);
                    if (mode[0]) spi_miso = outgoing[bit_idx];
                    else incoming[bit_idx] = gpio_out[1];
                    @(gpio_out[0]);
                    trailing_at = $time;
                    if (gpio_out[0] !== mode[1] || gpio_out[3] !== 0 ||
                        trailing_at - leading_at != 60)
                        $fatal(1, "invalid SPI trailing edge or high/active half-cycle");
                    if (mode[0]) incoming[bit_idx] = gpio_out[1];
                end
                if (incoming !== spi_tx_word(byte_idx))
                    $fatal(1, "SPI mode %0d byte %0d sent %02x", mode, byte_idx, incoming);
            end
            @(posedge gpio_out[3]);
            if (gpio_out[0] !== mode[1]) $fatal(1, "SPI CS released with clock active");
        end
    endtask

    task spi_test;
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1)
                host_write(4, {24'b0, spi_tx_word(i)});
            fork
                spi_slave();
                host_write(0, 1);
            join
            for (i = 0; i < 4; i = i + 1)
                check_rx(spi_rx_word(i));
        end
    endtask

    task i2c_start;
        begin
            @(negedge sda);
            if (!scl) $fatal(1, "expected I2C START while SCL high");
            @(negedge scl);
        end
    endtask

    task i2c_stop;
        begin
            @(posedge scl);
            @(posedge sda);
            if (!scl) $fatal(1, "expected I2C STOP while SCL high");
        end
    endtask

    task i2c_receive(input [7:0] expected, input ack);
        integer bit_idx;
        reg [7:0] data;
        time low_at, high_at;
        begin
            low_at = $time;
            for (bit_idx = 7; bit_idx >= 0; bit_idx = bit_idx - 1) begin
                @(posedge scl);
                high_at = $time;
                if (high_at - low_at < 13 * clock_mhz)
                    $fatal(1, "I2C low phase shorter than 1.3 us");
                data[bit_idx] = sda;
                @(negedge scl);
                low_at = $time;
                if (low_at - high_at < 6 * clock_mhz)
                    $fatal(1, "I2C high phase shorter than 0.6 us");
            end
            if (data !== expected) $fatal(1, "I2C expected %02x, got %02x", expected, data);
            slave_sda_low = ack;
            @(posedge scl);
            if (sda !== !ack || gpio_oe[1] !== 0)
                $fatal(1, "I2C controller failed to release SDA for target ACK/NACK");
            @(negedge scl);
            slave_sda_low = 0;
        end
    endtask

    task i2c_send(input [7:0] data);
        integer bit_idx;
        begin
            for (bit_idx = 7; bit_idx >= 0; bit_idx = bit_idx - 1) begin
                slave_sda_low = !data[bit_idx];
                @(posedge scl);
                if (sda !== data[bit_idx] || gpio_oe[1] !== 0)
                    $fatal(1, "I2C controller drove SDA during read");
                @(negedge scl);
            end
            slave_sda_low = 0;
            @(posedge scl);
            if (sda !== 1) $fatal(1, "I2C controller failed to NACK final byte");
            @(negedge scl);
        end
    endtask

    task check_fault;
        begin
            @(negedge clk);
            host_addr = 1;
            #1;
            while (!host_rdata[3]) begin
                @(negedge clk);
                #1;
            end
            if (host_rdata[3:0] !== 4'hA || gpio_oe !== 0)
                $fatal(1, "fault did not stop execution and release pins");
        end
    endtask

    task i2c_target;
        begin
            i2c_start();
            if (scenario == 5) begin
                slave_scl_low = 1;
                check_fault();
                slave_scl_low = 0;
            end else if (scenario == 4) begin
                i2c_receive(8'ha0, 0);
                i2c_stop();
                check_fault();
            end else begin
                fork
                    begin
                        slave_scl_low = 1;
                        repeat (6 * clock_mhz) @(negedge clk);
                        slave_scl_low = 0;
                    end
                    i2c_receive(8'ha0, 1);
                join
                i2c_receive(8'h04, 1);
                @(posedge scl);
                i2c_start();
                i2c_receive(8'ha1, 1);
                i2c_send(8'h76);
                i2c_stop();
                check_rx(8'h76);
            end
        end
    endtask

    task i2c_test;
        begin
            host_write(4, 8'h50);
            host_write(4, 8'h04);
            fork
                host_write(0, 1);
                i2c_target();
            join
        end
    endtask

    initial begin
        if (!$value$plusargs("scenario=%d", scenario) ||
            !$value$plusargs("mode=%d", mode) ||
            !$value$plusargs("bit_clocks=%d", bit_clocks) ||
            !$value$plusargs("clock_mhz=%d", clock_mhz) ||
            !$value$plusargs("words=%d", word_count) ||
            !$value$plusargs("image=%s", image_path))
            $fatal(1, "missing test configuration");
        $readmemh(image_path, program_image, 0, word_count - 1);
        repeat (4) @(negedge clk);
        rst_n = 1;
        host_write(2, 0);
        for (word_idx = 0; word_idx < word_count; word_idx = word_idx + 1)
            host_write(3, program_image[word_idx]);

        case (scenario)
            0: uart_tx_test();
            1: uart_rx_test();
            2: spi_test();
            3, 4, 5: i2c_test();
            default: $fatal(1, "unknown scenario");
        endcase
        host_write(0, 2);
        host_addr = 1;
        #1;
        if (gpio_oe !== 0 || host_rdata[0] !== 0)
            $fatal(1, "STOP did not release outputs");
        $display("PASS scenario=%0d mode=%0d clock=%0d MHz", scenario, mode, clock_mhz);
        $finish;
    end

    initial begin
        #500000;
        $fatal(1, "test timeout");
    end
endmodule
