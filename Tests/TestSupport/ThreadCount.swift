import Darwin

/// How many threads this process has right now, asked of the kernel.
public enum ThreadCount {
  public static var current: Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
    for index in 0 ..< Int(count) {
      mach_port_deallocate(mach_task_self_, list[index])
    }
    let bytes = vm_size_t(count) * vm_size_t(MemoryLayout<thread_t>.size)
    vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), bytes)
    return Int(count)
  }
}
