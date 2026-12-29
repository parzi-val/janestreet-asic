    reg ethernet_mode = 0;
    reg usb_wr = 0;
    reg [7:0] usb_addr = 0;
    reg [31:0] usb_data = 0;
    wire [31:0] usb_result;
    wire usb_running;
    reg [1:0] usb_pins = 2'b01;
    wire [1:0] usb_out, usb_oe;
    dual_receiver
`ifdef DUAL_RECEIVER_INDEPENDENT_CRC
        #(.SHARED_CRC(0))
`endif
        rx (
            .clk(clk), .rst_n(!rst), .ethernet_mode(ethernet_mode),
            .usb_wr(usb_wr), .usb_addr(usb_addr), .usb_data(usb_data),
            .usb_result(usb_result), .usb_running(usb_running),
            .usb_pins(usb_pins), .usb_out(usb_out), .usb_oe(usb_oe),
            .ethernet_rx_p(rx_p), .ethernet_rx_n(rx_n), .ethernet_data(rx_data),
            .ethernet_valid(rx_valid), .ethernet_good(rx_good), .ethernet_error(rx_error)
        );

    integer usb_reply_symbols = 0;
    localparam [15:0] NAK_SYMBOLS = 16'b1010101100111001;

    always @(posedge usb_oe[0]) begin : check_nak
        integer symbol_index;
        reg [1:0] expected;
        for (symbol_index = 0; symbol_index < 19; symbol_index = symbol_index + 1) begin
            if (symbol_index < 16)
                expected = NAK_SYMBOLS[15-symbol_index] ? 2'b10 : 2'b01;
            else
                expected = symbol_index == 18 ? 2'b01 : 2'b00;
            repeat (40) begin
                @(negedge clk);
                if (usb_oe !== 2'b11 || usb_out !== expected)
                    $fatal(1, "Bad USB NAK symbol %0d", symbol_index);
            end
            usb_reply_symbols = usb_reply_symbols + 1;
        end
        @(negedge clk);
        if (usb_oe !== 2'b00) $fatal(1, "USB did not release the pair");
    end

    task automatic write_usb(input [7:0] addr, input [31:0] data);
        @(negedge clk);
        usb_addr = addr;
        usb_data = data;
        usb_wr = 1;
        @(negedge clk);
        usb_wr = 0;
    endtask

    task automatic send_usb_bit(input bit value);
        if (!value) usb_pins = ~usb_pins;
        repeat (40) @(negedge clk);
    endtask

    task automatic send_usb_in(input [15:0] token);
        reg [23:0] packet;
        integer i, ones;
        packet = {token, 8'h69};
        repeat (7) send_usb_bit(0);
        send_usb_bit(1);
        ones = 1;
        for (i = 0; i < 24; i = i + 1) begin
            send_usb_bit(packet[i]);
            ones = packet[i] ? ones + 1 : 0;
            if (ones == 6) begin
                send_usb_bit(0);
                ones = 0;
            end
        end
        usb_pins = 2'b00;
        repeat (80) @(negedge clk);
        usb_pins = 2'b01;
        repeat (900) @(negedge clk);
    endtask

    task automatic check_usb(input [10:0] target, input [15:0] valid_token);
        integer start_symbols;
        start_symbols = usb_reply_symbols;
        write_usb(8'h42, {21'b0, target});
        write_usb(8'h40, 32'h1);
        if (!usb_running) $fatal(1, "USB did not start in USB mode");
        send_usb_in(valid_token ^ 16'h8000);
        usb_addr = 8'h45;
        #1;
        if (usb_result !== 32'h00010000 || usb_reply_symbols != start_symbols)
            $fatal(1, "USB did not reject a bad CRC: %08x", usb_result);
        @(negedge clk);
        send_usb_in(valid_token);
        #1;
        if (usb_result !== 32'h00010001 || usb_reply_symbols != start_symbols + 19)
            $fatal(1, "USB did not NAK a valid token: %08x", usb_result);
    endtask
