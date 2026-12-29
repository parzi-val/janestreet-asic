`default_nettype none
// Receive a break + training byte + sequence + payload + CRC without host service.
// One 64-entry ring in the otherwise idle Resident memory, four words per slot.
module link_rx (
    input wire clk, rst_n, wr, rd,
    input wire [7:0] addr, gpio,
    input wire [31:0] data,
    output reg [31:0] result,
    output reg running,
    output wire mem_wr, mem_rd,
    output wire [7:0] mem_addr,
    output wire [15:0] mem_data,
    input wire [15:0] mem_q
);
    reg [9:0] minimum, maximum;
    reg [2:0] pin;
    reg [7:0] polynomial;
    reg [15:0] break_ticks, silence;
    localparam SEEK=0, TRAIN_START=1, TRAIN=2, WAIT_START=3, SAMPLE=4,
               CHECK=5, GAP=6, RATE=7, DELIVER=8, BAD=9, QUIET=10;
    reg [3:0] state, count;
    reg stopping;
    // Once a valid packet reaches GAP, serialize its remaining reports
    // before acknowledging STOP. Earlier reception can still be aborted.
    wire publishing = state == GAP || state == RATE || state == DELIVER;
    wire start = wr && addr == 8'h40 && data[0] && !data[1] && !running &&
                 minimum >= 16 && maximum >= minimum && maximum <= 1000 &&
                 break_ticks >= {2'b0, maximum, 4'b0} && silence > break_ticks;
    // Leaving the mode relinquishes the SRAM, including unread records.
`ifdef AUTONOMOUS_ETHERNET
    wire retain_mode = data[2:0] == 2;
`else
    wire retain_mode = data[1:0] == 2;
`endif
    wire relinquish = wr && addr == 8'h38 && !retain_mode && !running && !mem_wr;
    wire stop = wr && addr == 8'h40 && data[1];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running <= 0;
            stopping <= 0;
            minimum <= 0;
            maximum <= 0;
            pin <= 0;
            polynomial <= 0;
            break_ticks <= 0;
            silence <= 0;
        end else begin
            if (stop && publishing) stopping <= 1;
            if ((stop || stopping) && !publishing) begin
                running <= 0;
                stopping <= 0;
            end
            else if (start) running <= 1;
            if (!running && wr && addr == 8'h42)
                {polynomial, pin, maximum, minimum} <= data[30:0];
            if (!running && wr && addr == 8'h43)
                {silence, break_ticks} <= data;
        end
    end

    reg [1:0] field;
    reg [15:0] ticks, duration, idle;
    reg [10:0] period, verified, timer;
    reg [7:0] seq, payload, shift, crc, expected;
    reg prev, anchored, quiet_sent;
    wire rx = gpio[pin];
    wire falling = prev && !rx;
    wire rising = !prev && rx;
    wire [7:0] distance = seq - expected;
    wire [15:0] interval = duration + 1'b1;
    wire [15:0] trained_ticks = {5'b0,period};
    wire [7:0] crc_next = (crc >> 1) ^ ((crc[0] ^ rx) ? polynomial : 8'b0);

    // Reports are spaced by three clocks to serialize their SRAM writes.
    reg [19:0] report;
    reg [1:0] phase;
    reg [15:0] stamp;
    wire emit = |report[19:16] && phase == 0 && running;
    always @* begin
        report = 0;
        case (state)
            CHECK: if (shift != crc) report = {4'd4, 8'b0, shift};
                   else if (anchored && distance[7]) report = {4'd7, 8'b0, seq};
            GAP: if (anchored && distance != 0) report = {4'd3, expected, distance};
            RATE: if (period != verified) report = {4'd1, 5'b0, period};
            DELIVER: report = {4'd2, seq, payload};
            BAD: report = {4'd5, 16'd1};
            QUIET: report = {4'd6, 8'b0, expected - 8'd1};
            default: report = 0;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= SEEK;
            prev <= 1;
            ticks <= 0;
            idle <= 0;
            duration <= 0;
            verified <= 0;
            anchored <= 0;
            quiet_sent <= 0;
            expected <= 0;
            period <= 0;
            timer <= 0;
            count <= 0;
            field <= 0;
            seq <= 0;
            payload <= 0;
            shift <= 0;
            crc <= 0;
        end else if (!running || ((stop || stopping) && !publishing)) begin
            state <= SEEK;
            prev <= rx;
            ticks <= 0;
            idle <= 0;
            duration <= 0;
            verified <= 0;
            anchored <= 0;
            quiet_sent <= 0;
            expected <= 0;
        end else begin
            ticks <= ticks + 1'b1;
            prev <= rx;
            if (rx != prev) duration <= 0;
            else if (!(&duration)) duration <= duration + 1'b1;
            if (!rx) begin
                idle <= 0;
                quiet_sent <= 0;
            end
            else if (idle < silence) idle <= idle + 1'b1;
            // Reacquire even after a truncated packet or a stuck-low line.
            if (rising && duration >= break_ticks - 1'b1) state <= TRAIN_START;
            else case (state)
                SEEK: if (rx && idle == silence && anchored && !quiet_sent) begin
                    state <= QUIET;
                    quiet_sent <= 1;
                end
                TRAIN_START: if (falling) begin
                    count <= 0;
                    state <= TRAIN;
                end else if (duration >= break_ticks) state <= BAD;
                TRAIN: if (prev != rx) begin
                    if (interval < {6'b0,minimum} || interval > {6'b0,maximum} ||
                        (count != 0 && (interval > trained_ticks + 16'd2 || interval + 16'd2 < trained_ticks)))
                        state <= BAD;
                    else begin
                        if (count == 0) period <= interval[10:0];
                        count <= count + 1'b1;
                        if (count == 8) begin
                            state <= WAIT_START;
                            field <= 0;
                            crc <= 0;
                        end
                    end
                end else if (duration >= {6'b0,maximum}) state <= BAD;
                WAIT_START: if (falling) begin
                    timer <= period >> 1;
                    count <= 0;
                    state <= SAMPLE;
                end else if (duration >= break_ticks) state <= BAD;
                SAMPLE: if (timer > 1) timer <= timer - 1'b1;
                else begin
                    timer <= period;
                    count <= count + 1'b1;
                    if (count == 0) begin
                        if (rx) state <= BAD;
                    end else if (count <= 8) begin
                        shift <= {rx, shift[7:1]};
                        if (field != 2) crc <= crc_next;
                    end else if (!rx) state <= BAD;
                    else if (field == 2) state <= CHECK;
                    else begin
                        if (field == 0) seq <= shift;
                        else payload <= shift;
                        field <= field + 1'b1;
                        state <= WAIT_START;
                    end
                end
                CHECK: if (phase == 0)
                    state <= (shift != crc || (anchored && distance[7])) ? SEEK : GAP;
                GAP: if (phase == 0) state <= RATE;
                RATE: if (phase == 0) begin
                    verified <= period;
                    state <= DELIVER;
                end
                DELIVER: if (phase == 0) begin
                    anchored <= 1;
                    expected <= seq + 1'b1;
                    state <= SEEK;
                end
                default: if (phase == 0) state <= SEEK;
            endcase
        end
    end

    reg [6:0] head, tail;
    reg [15:0] drops, last_stamp, front_data, front_stamp;
    reg [3:0] tag, front_tag;
    reg [1:0] fetch, response;
    wire full = head == (tail ^ 7'h40);
    wire ready = fetch == 3 && response == 0;
    wire pop = rd && addr == 8'h45 && ready;
    wire push = emit && (!full || pop);
    assign mem_wr = push || phase != 0;
    assign mem_rd = !mem_wr && head != tail && fetch != 3;
    assign mem_addr = mem_wr ? {tail[5:0],phase} : {head[5:0],fetch};
    assign mem_data = phase == 0 ? report[15:0] : phase == 1 ? stamp : {12'b0,tag};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 0;
            head <= 0;
            tail <= 0;
            drops <= 0;
            last_stamp <= 0;
            stamp <= 0;
            tag <= 0;
            fetch <= 0;
            response <= 0;
            front_data <= 0;
            front_stamp <= 0;
            front_tag <= 0;
        end else if (start || relinquish) begin
            phase <= 0;
            head <= 0;
            tail <= 0;
            drops <= 0;
            last_stamp <= 0;
            fetch <= 0;
            response <= 0;
        end else begin
            if (push) begin
                stamp <= ticks;
                tag <= report[19:16];
                phase <= 1;
            end else if (phase == 1) phase <= 2;
            else if (phase == 2) begin
                tail <= tail + 1'b1;
                phase <= 0;
            end
            if (emit && !push && !(&drops)) drops <= drops + 1'b1;
            if (pop) begin
                head <= head + 1'b1;
                last_stamp <= front_stamp;
                fetch <= 0;
            end else if (mem_rd) fetch <= fetch + 1'b1;
            response <= mem_rd ? fetch + 1'b1 : 0;
            case (response)
                1: front_data <= mem_q;
                2: front_stamp <= mem_q;
                3: front_tag <= mem_q[3:0];
                default: ;
            endcase
        end
    end

    always @* begin
        case (addr)
            8'h41: result = {21'b0, tail - head, 1'b0, |drops, ready, running};
            8'h45: result = ready ? {12'b0, front_tag, front_data} : 0;
            8'h46: result = {16'b0, drops};
            8'h48: result = {16'b0, last_stamp};
            8'h49: result = {16'b0, ticks};
            default: result = 0;
        endcase
    end
endmodule
`default_nettype wire
