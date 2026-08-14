//testbench for i2c address translator 

module i2c_addr_translator_tb;

    reg  clk = 0;
    reg  rst_n = 0;
    reg  scl = 1;
    reg  sda_drv = 0;          // 1 = master pulls SDA low
    wire sda = sda_drv ? 1'b0 : 1'bz;

    pullup(sda);                // models the bus pull-up resistor

    always #10 clk = ~clk;      // 50 MHz system clock

    // Device under test: translator in front of "Device B"
    i2c_addr_translator #(.NEW_ADDR(7'h49)) translator (
        .clk(clk), .rst_n(rst_n), .sda(sda), .scl(scl)
    );

    // Plain slave model standing in for "Device A" (no translation)
    i2c_addr_translator #(.NEW_ADDR(7'h48)) deviceA (
        .clk(clk), .rst_n(rst_n), .sda(sda), .scl(scl)
    );
   
    localparam integer BIT_TIME = 1250; // ns, ~400 kHz half bit period

    task i2c_start; begin
        sda_drv = 0; 
        scl = 1;
        #BIT_TIME;
        sda_drv = 1; 
        #BIT_TIME;     // SDA falls while SCL high = START
        scl = 0; 
        #BIT_TIME;
    end
    endtask

    task i2c_stop; begin
        sda_drv = 1;
        scl = 0; 
        #BIT_TIME;
        scl = 1; 
        #BIT_TIME;
        sda_drv = 0; 
        #BIT_TIME;     // SDA rises while SCL high = STOP
    end 
    endtask

    task i2c_write_bit(input b); begin
        sda_drv = (b == 1'b0);
        #BIT_TIME; 
        scl = 1; 
        #BIT_TIME; 
        scl = 0; 
        #BIT_TIME;
    end 
    endtask

    task i2c_read_bit(output b); begin
        sda_drv = 0;
        #BIT_TIME; scl = 1; 
        #(BIT_TIME/2); 
        b = sda; 
        #(BIT_TIME/2); 
        scl = 0; 
        #BIT_TIME;
    end 
    endtask
   
    task i2c_write_byte(input [7:0] data, output ack); 
    begin: task_1
        integer i;
        for (i = 7; i >= 0; i = i - 1) i2c_write_bit(data[i]);
        i2c_read_bit(ack); // ack == 0 means it was ACKed
    end 
    endtask
//
    task i2c_read_byte(output [7:0] data); 
    begin: task_2
        integer i;
        reg b;   
        data = 8'h00;
        for (i = 7; i >= 0; i = i - 1) 
        begin
            i2c_read_bit(b);
            data = {data[6:0], b};
        end
        i2c_write_bit(1'b1); // master releases = NACK 
    end 
    endtask

    reg ack;
    reg [7:0] rdata;

    initial begin
        rst_n = 0; 
        #200; 
        rst_n = 1; 
        #200;

        // ---- Test 1: Device A at its real address 0x48 ----
        $display("\n--- Test 1: Device A @ 0x48 ---");
        i2c_start;
        i2c_write_byte({7'h48, 1'b0}, ack);
        if (ack) 
            $display("FAIL: no ACK from 0x48");
        else     
            $display("PASS: 0x48 ACKed");
        i2c_write_byte(8'hCC, ack);
        i2c_stop;
        #2000;

        i2c_start;
        i2c_write_byte({7'h48, 1'b1}, ack);
        i2c_read_byte(rdata);
        i2c_stop;
        $display("Device A read back 0x%0h (expect 0xcc)", rdata);
        #2000;

        // ---- Test 2: Device B through the translator, at 0x49 ----
        $display("\n--- Test 2: Device B @ translated 0x49 ---");
        i2c_start;
        i2c_write_byte({7'h49, 1'b0}, ack);
        if (ack) 
            $display("FAIL: translator did not ACK 0x49");
        else     
            $display("PASS: translator ACKed 0x49");
        i2c_write_byte(8'h5A, ack);
        i2c_stop;
        #2000;

        i2c_start;
        i2c_write_byte({7'h49, 1'b1}, ack);
        i2c_read_byte(rdata);
        i2c_stop;
        $display("Device B read back 0x%0h (expect 0x5a)", rdata);
        #2000;

        $display("\nDone.");
        $finish;
    end

endmodule
