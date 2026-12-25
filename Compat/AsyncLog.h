// Disk access is confined to one worker queue, never the drawing caller.
static pthread_mutex_t TELogQueueLock = PTHREAD_MUTEX_INITIALIZER;
static NSUInteger TELogPending, TELogDropped;
static char TELogQueueIdentity;
static dispatch_queue_t TELogWorker(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("org.tweetenabler.compatibility.log", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(queue, &TELogQueueIdentity, &TELogQueueIdentity, NULL);
    });
    return queue;
}
static void TEWriteLog(NSString *path, NSDate *at, NSString *message) {
    int old = open(path.fileSystemRepresentation, O_RDWR);
    struct stat st;
    if (old >= 0) {
        if (fstat(old, &st) == 0) {
            if (st.st_size > 512 * 1024) {
                char *tail = malloc(128 * 1024);
                if (tail) {
                    ssize_t n = pread(old, tail, 128 * 1024, st.st_size - 128 * 1024);
                    if (n > 0 && ftruncate(old, 0) == 0) {
                        lseek(old, 0, SEEK_SET);
                        write(old, tail, (size_t)n);
                    }
                    free(tail);
                }
            }
            if ((st.st_mode & 0777) != 0600) fchmod(old, 0600);
        }
        close(old);
    }
    NSData *line = [[NSString stringWithFormat:@"%@ %@\n", at, message]
        dataUsingEncoding:NSUTF8StringEncoding];
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd >= 0) {
        write(fd, line.bytes, line.length);
        close(fd);
    }
}
static void Log(NSString *message) {
    if (!LogPath || !message) return;
    pthread_mutex_lock(&TELogQueueLock);
    if (TELogPending >= 128) {
        TELogDropped++;
        pthread_mutex_unlock(&TELogQueueLock);
        return;
    }
    TELogPending++;
    pthread_mutex_unlock(&TELogQueueLock);
    NSString *path = [LogPath copy], *entry = [message copy];
    NSDate *at = NSDate.date;
    dispatch_async(TELogWorker(), ^{
        @autoreleasepool {
            pthread_mutex_lock(&TELogQueueLock);
            NSUInteger dropped = TELogDropped;
            TELogDropped = 0;
            pthread_mutex_unlock(&TELogQueueLock);
            if (dropped)
                TEWriteLog(
                    path, at,
                    [NSString stringWithFormat:@"native-log dropped=%lu", (unsigned long)dropped]);
            TEWriteLog(path, at, entry);
            pthread_mutex_lock(&TELogQueueLock);
            TELogPending--;
            pthread_mutex_unlock(&TELogQueueLock);
        }
    });
}
// Used by the 5.0.3 module; drawing code must not wait for the queue.
static inline void TEFlushLogs(void) {
    if (!dispatch_get_specific(&TELogQueueIdentity))
        dispatch_sync(TELogWorker(), ^{
                      });
}
