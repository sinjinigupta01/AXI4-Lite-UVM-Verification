// Count from first acceptance.
reg [2:0] write_age;
reg [1:0] read_age, half_wait, b_wait, r_wait;
wire half_pending = pending_a ^ pending_w;
wire start_write = (awready && awvalid) || (wready && wvalid);

always @(posedge clk) begin
  if (!rst_n) begin
    write_age <= 0;
    read_age <= 0;
    half_wait <= 0;
    b_wait <= 0;
    r_wait <= 0;
  end else begin
    // Bound only master delays.
    if (half_wait == 2) assume(pending_a ? wvalid : awvalid);
    if (b_wait == 2) assume(bready);
    if (r_wait == 2) assume(rready);
    half_wait <= half_pending && !(pending_a ? wvalid : awvalid) ? half_wait + 1'b1 : 0;
    b_wait <= bvalid && !bready ? b_wait + 1'b1 : 0;
    r_wait <= rvalid && !rready ? r_wait + 1'b1 : 0;

    if (bvalid && bready) write_age <= 0;
    else if (start_write || write_age != 0) write_age <= write_age + 1'b1;
    if (rvalid && rready) read_age <= 0;
    else if ((arvalid && arready) || read_age != 0) read_age <= read_age + 1'b1;

    if (past_valid) begin
      assert((write_age != 0) == (pending_a || pending_w));
      assert((read_age != 0) == pending_r);
      if (write_age == 7) assert(bvalid && bready);
      if (read_age == 3) assert(rvalid && rready);
      cover(write_age == 7 && bvalid && bready);
      cover(read_age == 3 && rvalid && rready);
    end
  end
end
