// SPDX-License-Identifier: GPL-3.0-or-later
#include "../src/microphone_audiorelay.h"
#include "../src/microphone_timer.h"
#include <cmath>
#include <iostream>
int main(){
  microphone::audio_relay_sink sink;microphone::pacer pacer;
  if(!sink.open()){std::cerr<<"Signed microphone control unavailable\n";return 1;}
  const auto start=std::chrono::steady_clock::now();auto deadline=start;
  unsigned written=0;
  for(unsigned tick=0;tick<1000;++tick){
    const int count=sink.needed_frames();
    if(count<0)return 2;
    for(int frame=0;frame<count;++frame){
      std::array<int16_t,480> pcm{};
      for(unsigned i=0;i<480;++i)pcm[i]=int16_t(std::sin(double(uint64_t(written)*480+i)*2.*3.141592653589793*440./48000.)*8192.);
      if(!sink.write(pcm))return 3;
      ++written;
    }
    if(tick%100==0)std::cout<<"tick="<<tick<<" written="<<written<<" queueBytes="<<sink.queued_bytes()<<std::endl;
    deadline+=std::chrono::milliseconds(10);pacer.wait_until(deadline);
  }
  std::cout<<"frames="<<written<<" elapsedMs="<<std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now()-start).count()<<std::endl;
}
