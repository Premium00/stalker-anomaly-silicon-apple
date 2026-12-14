#pragma	once

class smapvis : public R_feedback
{
public:
	enum
	{
		state_counting = 0,
		state_working = 1,
		state_usingTC = 3,
	} state;

	xr_vector<dxRender_Visual*> invisible;

	u32 frame_sleep;
	u32 test_count;
	u32 test_current;
	dxRender_Visual* testQ_V;
	u32 testQ_id;
	u32 testQ_frame;
	bool testQ_pending; // a query is issued and its result not read yet
public:
	smapvis();
	~smapvis();

	void invalidate();
	void begin(); // should be called before 'marker++' and before graph-build
	void end();
	void mark();
	// should be called when no rendering of light is supposed; without force it does not wait for the GPU: a result that
	// is not ready yet is read on a later frame (on Metal the previous frame is often still in flight)
	void flushoccq(bool force = false);

	void resetoccq();

	IC bool sleep() { return Device.dwFrame > frame_sleep; }

	virtual void rfeedback_static(dxRender_Visual* V);
};
