`default_nettype none

module rule_lane #(
    parameter LANE = 1'b0
) (
    input  wire        clk, rst_n,
    input  wire        host_wr, host_rd,
    input  wire [3:0]  host_addr,
    input  wire [31:0] host_wdata,
    output reg  [31:0] host_rdata,
    input  wire [7:0]  gpio_in,
    output wire [7:0]  gpio_out, gpio_oe,
    output reg         running, cold_pending,
    output reg  [6:0]  cold_key,
    input  wire        cold_done,
    input  wire [15:0] cold_action
);
    reg [30:0] rules [0:7];
    reg [7:0] valid;
    reg [2:0] input_pin;
    reg [1:0] output_pin;
    reg open_drain;
    reg [4:0] initial_state, state;
    reg [7:0] initial_timer, timer;
    reg [15:0] prescaler, prescale_count;
    reg [1:0] drive;
    reg previous;
    reg [15:0] retired, dropped;

    wire pin_level = gpio_in[input_pin];
    wire serial_enabled, serial_selected, serial_bit, framed_rx, framed_tx;
    // In framed receive the start edge arms the timer. Bit transitions during
    // the frame must leave the sampling schedule alone.
    wire edge_seen = pin_level != previous && !(serial_enabled && (framed_rx || framed_tx) && timer != 0);
    wire tick = prescale_count == 0;
    wire timeout = timer == 1 && tick;
    wire [1:0] event_code = edge_seen ? (pin_level ? 2'd1 : 2'd2) :
                            timeout ? 2'd3 : 2'd0;
    wire [6:0] key = {event_code, state};
    wire stop = host_wr && host_addr == 0 && host_wdata[1];
    wire start = host_wr && host_addr == 0 && host_wdata[0] && !running && !stop;
    wire program_rule = host_wr && host_addr[3] && !running;
    wire [7:0] pin_mask = 8'b1 << {LANE, output_pin};
    wire [31:0] serial_config, fifo_status, serial_rx;
    wire pin_enabled = serial_enabled ? serial_selected && !framed_rx : drive[1];
    wire pin_high = serial_enabled ? serial_bit : !open_drain && drive == 2'd3;
    assign gpio_out = pin_high ? pin_mask : 8'b0;
    assign gpio_oe = running && pin_enabled ? pin_mask : 8'b0;

    reg resident_hit, resident_serial;
    reg [15:0] resident_action;
    integer row;
    always @* begin
        // The lowest matching row wins. A zero mask bit is a wildcard.
        resident_hit = 0;
        resident_serial = 0;
        resident_action = 0;
        for (row = 7; row >= 0; row = row - 1) begin
            if (valid[row] && ((key ^ rules[row][6:0]) & rules[row][13:7]) == 0) begin
                resident_hit = 1;
                resident_serial = rules[row][30];
                resident_action = rules[row][29:14];
            end
        end
    end

    wire event_seen = event_code != 0 && (!serial_enabled || serial_selected);
    wire commit = cold_pending ? cold_done : event_seen && resident_hit;
    wire [15:0] action = cold_pending ? cold_action : resident_action;
    wire serial_action = !cold_pending && resident_serial;
    rule_serial serial (
        .clk(clk), .rst_n(rst_n), .running(running), .stop(stop),
        .write_config(host_wr && host_addr == 5 && !running),
        .write_tx(host_wr && host_addr == 6), .read_rx(host_rd && host_addr == 7),
        .host_wdata(host_wdata), .gpio_in(gpio_in),
        .operation(commit && serial_action ? action[6:5] : 2'b0),
        .timeout(timeout), .framed_rx(framed_rx), .framed_tx(framed_tx),
        .enabled(serial_enabled), .selected(serial_selected), .tx_bit(serial_bit),
        .config_data(serial_config), .fifo_status(fifo_status), .rx_data(serial_rx)
    );

    always @* begin
        case (host_addr)
            1: host_rdata = {24'b0, state, pin_enabled, cold_pending, running};
            2: host_rdata = {21'b0, open_drain, initial_state, output_pin, input_pin};
            3: host_rdata = {8'b0, prescaler, initial_timer};
            4: host_rdata = {dropped, retired};
            5: host_rdata = serial_config;
            6: host_rdata = fifo_status;
            7: host_rdata = serial_rx;
            default: host_rdata = 0;
        endcase
    end

    // Valid bits reset separately so the wide rule payload needs no reset tree.
    always @(posedge clk) begin
        if (program_rule)
            rules[host_addr[2:0]] <= {host_wdata[31:15], host_wdata[13:0]};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= 0;
            input_pin <= 0;
            output_pin <= 0;
            open_drain <= 0;
            initial_state <= 0;
            initial_timer <= 0;
            prescaler <= 0;
            prescale_count <= 0;
            previous <= 0;
            running <= 0;
            cold_pending <= 0;
            cold_key <= 0;
            state <= 0;
            drive <= 2'd1;
            timer <= 0;
            retired <= 0;
            dropped <= 0;
        end else begin
            previous <= pin_level;
            if (!running && host_wr) begin
                if (host_addr == 2)
                    {open_drain, initial_state, output_pin, input_pin} <= host_wdata[10:0];
                if (host_addr == 3)
                    {prescaler, initial_timer} <= host_wdata[23:0];
                if (program_rule)
                    valid[host_addr[2:0]] <= host_wdata[14];
            end

            if (stop) begin
                running <= 0;
                cold_pending <= 0;
                drive <= 2'd1;
            end else if (start) begin
                running <= 1;
                state <= initial_state;
                timer <= initial_timer;
                prescale_count <= prescaler;
                retired <= 0;
                dropped <= 0;
            end else if (running) begin
                if (prescale_count == 0) begin
                    prescale_count <= prescaler;
                    if (timer != 0) timer <= timer - 1'b1;
                end else begin
                    prescale_count <= prescale_count - 1'b1;
                end
                if (cold_pending && event_seen && dropped != 16'hffff)
                    dropped <= dropped + 1'b1;

                if (commit) begin
                    cold_pending <= 0;
                    state <= action[4:0];
                    if (!serial_action && action[6:5] != 0)
                        drive <= open_drain && action[6:5] == 2'd3 ? 2'd1 : action[6:5];
                    if (!action[15])
                        timer <= action[14:7];
                    if (retired != 16'hffff)
                        retired <= retired + 1'b1;
                end else if (!cold_pending && event_seen) begin
                    cold_pending <= 1;
                    cold_key <= key;
                end
            end
        end
    end
endmodule

`default_nettype wire
