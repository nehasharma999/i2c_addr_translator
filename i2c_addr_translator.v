// Module      : i2c_addr_translator
// FSM states  : IDLE -> ADDR_FETCH -> ACK_NACK -> RW -> ACK_NACK -> STOP -> IDLE

module i2c_addr_translator #(
    parameter [6:0]   NEW_ADDR = 7'h49,      // the new address that the master will use
    parameter integer CLK_FREQ = 50_000_000, // FPGA system clock (50MHz)
    parameter integer I2C_FREQ = 400_000     // I2C bus speed: 100_000 or 400_000
)(
    input  wire clk,
    input  wire rst_n,
    inout  wire sda,   // shared, open-drain data line
    input  wire scl    // serial clock line, master generates the clock for synchronisation
);
    
    // CLOCK UNIT: a simple counter that ticks at the I2C bit rate.
    localparam integer TICKS = CLK_FREQ / I2C_FREQ;
    reg [15:0] tick_cnt;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)                 
            tick_cnt <= 0;
        else if (tick_cnt == TICKS-1) 
            tick_cnt <= 0;
        else                     
            tick_cnt <= tick_cnt + 1;
    end

    // Bring SCL/SDA into our clock domain (2 flip-flop sync) and
    // remember last value so we can spot edges / START / STOP.
    reg scl_q1, scl_q2, scl_last;
    reg sda_q1, sda_q2, sda_last;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scl_q1 <= 1; scl_q2 <= 1; scl_last <= 1;
            sda_q1 <= 1; sda_q2 <= 1; sda_last <= 1;
        end else begin
            scl_q1 <= scl;    scl_q2 <= scl_q1;   scl_last <= scl_q2;
            sda_q1 <= sda;    sda_q2 <= sda_q1;   sda_last <= sda_q2;
        end
    end

    wire scl_now  = scl_q2;
    wire sda_now  = sda_q2;
    wire scl_rise = ( scl_now && !scl_last);
    wire scl_fall = (!scl_now &&  scl_last);
    wire start_bit = ( scl_now && scl_last &&  sda_last && !sda_now); // SDA falls, SCL high
    wire stop_bit  = ( scl_now && scl_last && !sda_last &&  sda_now); // SDA rises, SCL high

    // The 5 required FSM states
    localparam IDLE       = 3'd0,
               ADDR_FETCH = 3'd1,
               ACK_NACK   = 3'd2,
               RW         = 3'd3,
               STOP       = 3'd4;

    reg [2:0] state;
    reg [7:0] shreg;      // shifts the address byte / data byte in or out
    reg [3:0] cnt;        // counts bits 0-8
    reg       rw;         // 0 = write, 1 = read
    reg       match;      // did the received address match NEW_ADDR?
    reg       addr_phase; // 1 = we're ACKing the address, 0 = ACKing data
    reg [7:0] mem = 8'hA5;// tiny fake "device memory" byte for the demo
    reg       drive;      // 1 = pull SDA low right now

    // One simple always block: state, counters and shift registers.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= IDLE;
            cnt        <= 0;
            addr_phase <= 1;
            drive      <= 0;
        end else begin

            drive <= 0; // default: release the bus
            
            if (start_bit) begin
                // START (or repeated START) always restarts address capture
                state      <= ADDR_FETCH;
                cnt        <= 0;
                addr_phase <= 1;
            end 
            
            else if (stop_bit) begin
                // STOP always ends the transaction
                state <= IDLE;
            end 
            
            else begin
                case (state)

                    // capture the 7-bit address + R/W bit 
                    ADDR_FETCH: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_now}; // MSB first
                            cnt   <= cnt + 1;
                        end
                        if (cnt == 8 && scl_fall) begin
                            rw    <= shreg[0];
                            match <= (shreg[7:1] == NEW_ADDR); // address translation check
                            state <= ACK_NACK;
                            cnt   <= 0;
                        end
                    end

                    // ACK the address, or ACK a byte we wrote 
                    ACK_NACK: begin
                        if (addr_phase)
                            drive <= match;      // only ACK if the NEW address matched
                        else if (!rw)
                            drive <= 1'b1;       // WRITE: we ACK the data we received
                        // READ: the master ACKs/NACKs, we stay released

                        if (scl_fall) begin
                            cnt <= 0;
                            if (addr_phase) begin
                                addr_phase <= 0;
                                if (!match)
                                    state <= IDLE;      // wrong address, ignore rest
                                else begin
                                    state <= RW;
                                    if (rw) shreg <= mem; // preload byte to send back
                                end
                            end else begin
                                state <= STOP;          // data byte done, wait for STOP
                            end
                        end
                    end

                    //transfer one data byte, write or read
                    RW: begin
                        if (!rw) begin
                            // WRITE: master
                            if (scl_rise) begin
                                shreg <= {shreg[6:0], sda_now};
                                cnt   <= cnt + 1;
                            end
                            if (cnt == 8 && scl_fall) begin
                                mem   <= shreg;      // store master's data
                                state <= ACK_NACK;
                                cnt   <= 0;
                            end
                        end else begin
                            // READ: from master
                            drive <= ~shreg[7];      // send current MSB
                            if (scl_fall) begin
                                shreg <= {shreg[6:0], 1'b0};
                                cnt   <= cnt + 1;
                                if (cnt == 7) state <= ACK_NACK; // 8th bit just went out
                            end
                        end
                    end

                    default: ; // IDLE / STOP : nothing to do, just wait

                endcase
            end
        end
    end

    // Open-drain output: only ever pull low, or release (let pull-up win)
    assign sda = drive ? 1'b0 : 1'bz;

endmodule
