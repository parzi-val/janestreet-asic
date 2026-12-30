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
    output reg         running,
    output wire        cold_pending,
    output wire [6:0]  cold_key,
    input  wire        cold_done,
    input  wire [15:0] cold_action
);
    reg [30:0] rules [0:7];
    reg [7:0] valid;
    reg [2:0] input_pin;
    reg [1:0] output_pin;
    reg open_drain, paired;
    reg [2:0] secondary_pin;
    reg [4:0] initial_state, state;
    reg [7:0] initial_timer, timer;
    reg [15:0] prescaler, prescale_count;
    reg [1:0] drive;
    reg previous, secondary_previous, cold_sample;
    reg rule_pending;
    reg [6:0] rule_key;
    wire lookup_mode, lookup_pending;
    wire [6:0] lookup_key;

    // Response lookup owns the lane's half of the action table. Resident
    // rules keep dispatching even while the serial unit awaits the SRAM.
    assign cold_pending = lookup_mode ? lookup_pending : rule_pending;
    assign cold_key = lookup_mode ? lookup_key : rule_key;
    reg [15:0] retired, dropped;

    wire pin_level = gpio_in[input_pin];
    wire secondary_level = gpio_in[secondary_pin];
    wire serial_enabled, serial_selected, serial_bit, framed_rx, framed_tx;
    // Framed serial modes follow the timer while a frame is in progress.
    wire framing = serial_enabled && (framed_rx || framed_tx) && timer != 0;
    wire edge_seen = pin_level != previous && !framing;
    // The primary pin qualifies transitions on the second pin in paired mode.
    wire secondary_edge = paired && pin_level && secondary_level != secondary_previous;
    wire tick = prescale_count == 0;
    wire timeout = !paired && timer == 1 && tick;
    wire [1:0] event_code = edge_seen ? (pin_level ? 2'd1 : 2'd2) :
                            secondary_edge ? (secondary_level ? 2'd0 : 2'd3) :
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

    wire event_seen = (event_code != 0 || secondary_edge) && (!serial_enabled || serial_selected);
    wire commit = rule_pending ? cold_done : event_seen && resident_hit;
    wire [15:0] action = rule_pending ? cold_action : resident_action;
    wire serial_action = !rule_pending && resident_serial;
    // Sample at event dispatch so SRAM arbitration cannot change the branch decision.
    wire sampled_secondary = rule_pending ? cold_sample : secondary_level;
    // Framed RX SRAM timeout actions can qualify the start bit. They use
    // the primary input sampled at timeout, before SRAM arbitration.
    wire reject_start = rule_pending && cold_done && rule_key[6:5] == 2'd3 &&
                        !paired && serial_enabled && framed_rx &&
                        action[6:5] == 2'd2 && cold_sample;
    wire take_other_state = paired && action[14] && sampled_secondary != action[13];
    rule_serial serial (
        .clk(clk), .rst_n(rst_n), .running(running), .stop(stop),
        .write_config(host_wr && host_addr == 5 && !running),
        // A simultaneous read/write of RX is the combined FIFO exchange.
        .write_tx(host_wr && (host_addr == 6 || (host_rd && host_addr == 7))),
        .read_rx(host_rd && host_addr == 7),
        .host_wdata(host_wdata), .gpio_in(gpio_in),
        .operation(commit && serial_action ? action[6:5] : 2'b0),
        .lookup_mode(lookup_mode), .lookup_pending(lookup_pending), .lookup_key(lookup_key),
        .lookup_done(cold_done), .lookup_data(cold_action),
        .timeout(timeout), .framed_rx(framed_rx), .framed_tx(framed_tx),
        .enabled(serial_enabled), .selected(serial_selected), .tx_bit(serial_bit),
        .config_data(serial_config), .fifo_status(fifo_status), .rx_data(serial_rx)
    );

    always @* begin
        case (host_addr)
            1: host_rdata = {24'b0, state, pin_enabled, cold_pending, running};
            2: host_rdata = {17'b0, secondary_pin, paired, open_drain, initial_state, output_pin, input_pin};
            3: host_rdata = {8'b0, prescaler, initial_timer};
            4: host_rdata = {dropped, retired};
            5: host_rdata = serial_config;
            6: host_rdata = fifo_status;
            7: host_rdata = serial_rx;
            default: host_rdata = 0;
        endcase
    end

    // Valid bits reset separately so the wide rule payload needs no reset tree.
    // A running lane cannot change its rule payload. Keep the active state,
    // valid bits, serial actions and timer on the ordinary core clock.
    wire rules_clk;
`ifdef IHP_CONTROLLER_GATE
    sg13cmos5l_lgcp_1 rules_gate (
        .CLK(clk), .GATE(program_rule), .GCLK(rules_clk)
    );
`else
    reg write_enabled;
    // The simulation model follows the low-phase latch in the IHP clock gate.
    /* verilator lint_off LATCH */
    always @* if (!clk) write_enabled = program_rule;
    /* verilator lint_on LATCH */
    assign rules_clk = clk && write_enabled;
`endif
    always @(posedge rules_clk) begin
        if (program_rule)
            rules[host_addr[2:0]] <= {host_wdata[31:15], host_wdata[13:0]};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= 0;
            input_pin <= 0;
            output_pin <= 0;
            open_drain <= 0;
            paired <= 0;
            secondary_pin <= 0;
            initial_state <= 0;
            initial_timer <= 0;
            prescaler <= 0;
            prescale_count <= 0;
            previous <= 0;
            secondary_previous <= 0;
            cold_sample <= 0;
            running <= 0;
            rule_pending <= 0;
            rule_key <= 0;
            state <= 0;
            drive <= 2'd1;
            timer <= 0;
            retired <= 0;
            dropped <= 0;
        end else begin
            previous <= pin_level;
            secondary_previous <= secondary_level;
            if (!running && host_wr) begin
                if (host_addr == 2)
                    {secondary_pin, paired, open_drain, initial_state, output_pin, input_pin} <= host_wdata[14:0];
                if (host_addr == 3)
                    {prescaler, initial_timer} <= host_wdata[23:0];
                if (program_rule)
                    valid[host_addr[2:0]] <= host_wdata[14];
            end

            if (stop) begin
                running <= 0;
                rule_pending <= 0;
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
                if (event_seen && (rule_pending || (lookup_mode && !resident_hit)) && dropped != 16'hffff)
                    dropped <= dropped + 1'b1;

                if (commit) begin
                    rule_pending <= 0;
                    state <= reject_start ? initial_state :
                             take_other_state ? action[12:8] : action[4:0];
                    if (!serial_action && action[6:5] != 0)
                        drive <= open_drain && action[6:5] == 2'd3 ? 2'd1 : action[6:5];
                    if (reject_start)
                        timer <= 0;
                    else if (!paired && !action[15])
                        timer <= action[14:7];
                    if (retired != 16'hffff)
                        retired <= retired + 1'b1;
                end else if (!rule_pending && !lookup_mode && event_seen) begin
                    rule_pending <= 1;
                    rule_key <= key;
                    cold_sample <= paired ? secondary_level : pin_level;
                end
            end
        end
    end
endmodule

`default_nettype wire
